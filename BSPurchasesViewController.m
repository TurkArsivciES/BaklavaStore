#import "BSPurchasesViewController.h"
#import "BSPurchases.h"
#import "BSStore.h"
#import "BSFavorites.h"
#import "BSIconLoader.h"
#import "BSLocalization.h"
#import "BSPrivate.h"

@interface BSPurchasesViewController () <UISearchResultsUpdating>
@property (nonatomic, copy) NSArray<NSDictionary *> *apps;        // tüm liste
@property (nonatomic, copy) NSArray<NSDictionary *> *visibleApps; // süzülmüş
@property (nonatomic, copy) NSString *errorMessage;
@property (nonatomic, assign) BOOL loading;
@property (nonatomic, assign) NSInteger filter;          // BSPurchaseFilter
@property (nonatomic, assign) BOOL storeChecked;         // App Store kontrolü en az bir uygulama için cevap verdi mi
@property (nonatomic, strong) UISearchController *searchController;
@property (nonatomic, strong) NSDateFormatter *dateFormatter;
@end

typedef NS_ENUM(NSInteger, BSPurchaseFilter) {
	BSPurchaseFilterAll = 0,
	BSPurchaseFilterNotInstalled,
	BSPurchaseFilterRemoved,      // bu ülkenin App Store'unda artık yok
	BSPurchaseFilterOnStore,      // App Store'da hâlâ var
};

@implementation BSPurchasesViewController

- (instancetype)init
{
	return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad
{
	[super viewDidLoad];
	self.title = BSL(@"Purchased Apps");
	[self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"Cell"];

	self.dateFormatter = [NSDateFormatter new];
	self.dateFormatter.locale = [NSLocale localeWithLocaleIdentifier:[BSLocalization currentLanguage]];
	self.dateFormatter.dateStyle = NSDateFormatterMediumStyle;
	self.dateFormatter.timeStyle = NSDateFormatterNoStyle;

	self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
	self.searchController.searchResultsUpdater = self;
	self.searchController.obscuresBackgroundDuringPresentation = NO;
	self.searchController.searchBar.placeholder = BSL(@"Search purchased apps");
	self.navigationItem.searchController = self.searchController;
	self.navigationItem.hidesSearchBarWhenScrolling = NO;
	self.definesPresentationContext = YES;

	self.refreshControl = [UIRefreshControl new];
	[self.refreshControl addTarget:self action:@selector(reload) forControlEvents:UIControlEventValueChanged];
	[self updateFilterButton];

	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refreshInstalledState) name:UIApplicationWillEnterForegroundNotification object:nil];
	[self reload];
}

- (void)dealloc
{
	[[NSNotificationCenter defaultCenter] removeObserver:self];
}

#pragma mark - Yükleme

- (void)reload
{
	self.loading = YES;
	self.errorMessage = nil;
	[self.tableView reloadData];
	[BSPurchases loadPurchasedApps:^(NSArray<NSDictionary *> *apps, NSString *errorMessage) {
		self.loading = NO;
		self.errorMessage = errorMessage;
		self.apps = [self withInstalledState:apps ?: @[]];
		self.storeChecked = NO;
		[self applyFilter];
		[self.refreshControl endRefreshing];
		[self fetchStoreInfo];
	}];
}

- (NSArray *)withInstalledState:(NSArray<NSDictionary *> *)apps
{
	Class proxyClass = NSClassFromString(@"LSApplicationProxy");
	NSMutableArray *result = [NSMutableArray arrayWithCapacity:apps.count];
	for (NSDictionary *app in apps) {
		LSApplicationProxy *proxy = [proxyClass respondsToSelector:@selector(applicationProxyForIdentifier:)] ? [proxyClass applicationProxyForIdentifier:app[@"bundleId"]] : nil;
		NSMutableDictionary *copy = [app mutableCopy];
		copy[@"installed"] = @(proxy.bundleURL != nil);
		[result addObject:copy];
	}
	return result;
}

- (void)refreshInstalledState
{
	self.apps = [self withInstalledState:self.apps];
	[self applyFilter];
}

// Simge ve fiyat bilgisi App Store'dan (giriş gerektirmeyen arama servisi) tamamlanır.
- (void)fetchStoreInfo
{
	NSArray *ids = [self.apps valueForKey:@"appId"];
	if (ids.count == 0) return;
	[BSStore lookupAppsForAppIds:ids country:nil checkedCompletion:^(NSDictionary<NSNumber *, NSDictionary *> *found, NSSet<NSNumber *> *checked) {
		if (checked.count == 0) {
			// Hiç cevap gelmedi (bağlantı yok): hangi uygulamanın kaldırıldığı bilinmiyor.
			[self applyFilter];
			return;
		}
		self.storeChecked = YES;
		NSMutableArray *merged = [NSMutableArray arrayWithCapacity:self.apps.count];
		for (NSDictionary *app in self.apps) {
			NSDictionary *info = found[app[@"appId"]];
			if (!info) {
				// Cevap gelen parçadaydı ama sonuçta yok: bu ülkenin App Store'unda artık yok.
				NSMutableDictionary *copy = [app mutableCopy];
				if ([checked containsObject:app[@"appId"]]) copy[@"removed"] = @YES;
				[merged addObject:copy];
				continue;
			}
			NSMutableDictionary *copy = [app mutableCopy];
			[copy removeObjectForKey:@"removed"];
			for (NSString *key in @[@"artworkURL", @"paid", @"price", @"version"]) if (info[key]) copy[key] = info[key];
			if (!copy[@"seller"] && info[@"seller"]) copy[@"seller"] = info[@"seller"];
			copy[@"onStore"] = @YES;
			[merged addObject:copy];
		}
		self.apps = merged;
		[self applyFilter];
	}];
}

#pragma mark - Süzme

- (NSUInteger)countForFilter:(BSPurchaseFilter)filter
{
	NSUInteger count = 0;
	for (NSDictionary *app in self.apps) if ([self app:app passesFilter:filter]) count++;
	return count;
}

- (BOOL)app:(NSDictionary *)app passesFilter:(BSPurchaseFilter)filter
{
	switch (filter) {
		case BSPurchaseFilterNotInstalled: return ![app[@"installed"] boolValue];
		case BSPurchaseFilterRemoved:      return [app[@"removed"] boolValue];
		case BSPurchaseFilterOnStore:      return [app[@"onStore"] boolValue];
		default:                           return YES;
	}
}

- (void)updateFilterButton
{
	__weak typeof(self) weakSelf = self;
	NSArray *titles = @[BSL(@"All purchased apps"), BSL(@"Only apps not installed"), BSL(@"Removed from the App Store"), BSL(@"Still on the App Store")];
	NSArray *icons = @[@"square.grid.2x2", @"icloud.and.arrow.down", @"xmark.bin", @"bag"];
	NSMutableArray *actions = [NSMutableArray array];
	for (NSInteger f = 0; f < (NSInteger)titles.count; f++) {
		NSString *title = titles[f];
		// App Store kontrolü bitince kaldırılan/duran uygulama sayısı başlıkta görünür.
		if (f >= BSPurchaseFilterRemoved && self.storeChecked) title = [NSString stringWithFormat:@"%@ (%lu)", title, (unsigned long)[self countForFilter:f]];
		UIAction *action = [UIAction actionWithTitle:title image:[UIImage systemImageNamed:icons[f]] identifier:nil handler:^(UIAction *a) {
			weakSelf.filter = f; [weakSelf updateFilterButton]; [weakSelf applyFilter];
		}];
		action.state = self.filter == f ? UIMenuElementStateOn : UIMenuElementStateOff;
		// Kontrol bitmeden App Store'a göre süzülemez.
		if (f >= BSPurchaseFilterRemoved && !self.storeChecked) action.attributes = UIMenuElementAttributesDisabled;
		[actions addObject:action];
	}
	NSString *icon = self.filter != BSPurchaseFilterAll ? @"line.3.horizontal.decrease.circle.fill" : @"line.3.horizontal.decrease.circle";
	UIMenu *install = [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:[actions subarrayWithRange:NSMakeRange(0, 2)]];
	UIMenu *store = [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:[actions subarrayWithRange:NSMakeRange(2, 2)]];
	self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:icon]
	                                                                           menu:[UIMenu menuWithTitle:@"" children:@[install, store]]];
}

- (void)applyFilter
{
	NSString *query = [self.searchController.searchBar.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
	NSMutableArray *list = [NSMutableArray array];
	for (NSDictionary *app in self.apps) {
		if (![self app:app passesFilter:self.filter]) continue;
		if (query.length) {
			NSString *haystack = [NSString stringWithFormat:@"%@ %@ %@", app[@"name"] ?: @"", app[@"bundleId"] ?: @"", app[@"seller"] ?: @""];
			if ([haystack rangeOfString:query options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch].location == NSNotFound) continue;
		}
		[list addObject:app];
	}
	self.visibleApps = list;
	[self updateFilterButton];
	[self.tableView reloadData];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController
{
	[self applyFilter];
}

#pragma mark - Tablo

- (BOOL)showsStatusRow
{
	return self.loading || self.errorMessage || self.visibleApps.count == 0;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
	return [self showsStatusRow] ? 1 : self.visibleApps.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
	if (self.loading || self.errorMessage) return nil;
	if (self.visibleApps.count == self.apps.count) return BSLF(@"%lu apps", (unsigned long)self.apps.count);
	return BSLF(@"%lu / %lu apps", (unsigned long)self.visibleApps.count, (unsigned long)self.apps.count);
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
	if (self.loading) return nil;
	NSString *text = BSL(@"This list comes from the App Store's own records on this device. If an app is missing, open the App Store, go to your account > Purchased once, then pull down here to refresh.");
	if (self.filter == BSPurchaseFilterRemoved)
		text = [BSL(@"\"Removed\" means the app isn't on the App Store of the selected country anymore (it was removed or isn't sold there). Older versions may still download if this Apple ID owns them.") stringByAppendingFormat:@"\n\n%@", text];
	return text;
}

- (UIImage *)iconForApp:(NSDictionary *)app indexPath:(NSIndexPath *)indexPath
{
	UIImage *icon = [app[@"installed"] boolValue] ? BSInstalledAppIcon(app[@"bundleId"]) : nil;
	if (icon) return icon;
	NSString *url = app[@"artworkURL"];
	icon = BSCachedRemoteIcon(url);
	if (icon) return icon;
	if (url.length) {
		BSLoadRemoteIcon(url, ^(UIImage *image) {
			if (image && [self.tableView.indexPathsForVisibleRows containsObject:indexPath])
				[self.tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
		});
	}
	return BSPlaceholderIcon();
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
	UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Cell" forIndexPath:indexPath];
	UIListContentConfiguration *content = [UIListContentConfiguration subtitleCellConfiguration];
	content.secondaryTextProperties.color = [UIColor secondaryLabelColor];
	cell.accessoryView = nil;

	if ([self showsStatusRow]) {
		cell.accessoryType = UITableViewCellAccessoryNone;
		cell.selectionStyle = UITableViewCellSelectionStyleNone;
		content.textProperties.color = [UIColor secondaryLabelColor];
		if (self.loading) {
			content.text = BSL(@"Reading purchased apps…");
			UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
			[spinner startAnimating];
			cell.accessoryView = spinner;
		} else if (self.errorMessage) {
			content.text = BSL(@"Couldn't read the purchased apps.");
			content.secondaryText = self.errorMessage;
		} else if (self.apps.count == 0) {
			content.text = BSL(@"No purchased apps found on this device.");
		} else {
			content.text = BSL(@"No matching apps.");
		}
		cell.contentConfiguration = content;
		return cell;
	}

	NSDictionary *app = self.visibleApps[indexPath.row];
	content.text = app[@"name"];
	NSMutableArray *details = [NSMutableArray array];
	if ([app[@"installed"] boolValue]) [details addObject:BSL(@"Installed")];
	if ([app[@"removed"] boolValue]) [details addObject:BSL(@"Not on the App Store")];
	if ([app[@"hidden"] boolValue]) [details addObject:BSL(@"Hidden")];
	if (app[@"purchased"]) [details addObject:BSLocalDateText(app[@"purchased"], NO)];
	if (app[@"seller"]) [details addObject:app[@"seller"]];
	content.secondaryText = [details componentsJoinedByString:@" · "];
	content.secondaryTextProperties.numberOfLines = 1;
	content.image = [self iconForApp:app indexPath:indexPath];
	content.imageProperties.maximumSize = CGSizeMake(40, 40);
	content.imageProperties.reservedLayoutSize = CGSizeMake(40, 40);
	content.imageProperties.cornerRadius = 9;
	if ([BSFavorites isFavoriteApp:app[@"bundleId"]]) {
		UIImageView *star = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"star.fill"]];
		star.tintColor = [UIColor systemYellowColor];
		cell.accessoryView = star;
	}
	cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
	cell.selectionStyle = UITableViewCellSelectionStyleDefault;
	cell.contentConfiguration = content;
	return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
	[tableView deselectRowAtIndexPath:indexPath animated:YES];
	if ([self showsStatusRow]) {
		if (self.errorMessage) [self reload];
		return;
	}
	if (self.onSelect) self.onSelect(self.visibleApps[indexPath.row], [tableView cellForRowAtIndexPath:indexPath]);
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView leadingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath
{
	if ([self showsStatusRow]) return nil;
	NSDictionary *app = self.visibleApps[indexPath.row];
	BOOL favorite = [BSFavorites isFavoriteApp:app[@"bundleId"]];
	UIContextualAction *action = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
	                                                                     title:favorite ? BSL(@"Unfavorite") : BSL(@"Favorite")
	                                                                   handler:^(UIContextualAction *a, UIView *view, void (^done)(BOOL)) {
		done(YES);
		dispatch_async(dispatch_get_main_queue(), ^{
			if (favorite) {
				[BSFavorites removeFavoriteApp:app[@"bundleId"]];
			} else {
				NSMutableDictionary *entry = [NSMutableDictionary dictionary];
				for (NSString *key in @[@"bundleId", @"name", @"appId", @"artworkURL"]) if (app[key]) entry[key] = app[key];
				[BSFavorites addFavoriteApp:entry];
			}
			[[[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight] impactOccurred];
			[self.tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
		});
	}];
	action.image = [UIImage systemImageNamed:favorite ? @"star.slash" : @"star.fill"];
	action.backgroundColor = favorite ? [UIColor systemGrayColor] : [UIColor systemYellowColor];
	UISwipeActionsConfiguration *config = [UISwipeActionsConfiguration configurationWithActions:@[action]];
	config.performsFirstActionWithFullSwipe = YES;
	return config;
}

@end
