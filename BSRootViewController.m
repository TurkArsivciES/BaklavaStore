#import "BSRootViewController.h"
#import "BSLocalization.h"
#import "BSVersionPickerViewController.h"
#import "BSStore.h"
#import "BSBackup.h"
#import "BSBackupsViewController.h"
#import "BSIPAExport.h"
#import "BSLibraryViewController.h"
#import "BSPrivate.h"
#import "BSFavorites.h"
#import "BSFavoriteVersionsViewController.h"
#import "BSIconLoader.h"
#import "BSPurchasesViewController.h"
#import "BSIPADownloader.h"
#import "BSiTunesVersions.h"
#import "BSInstaller.h"
#import "BSAppSync.h"
#import "BSCompat.h"
#import "BSAppManager.h"
#import "BSUpdates.h"
#import "BSUpdatesViewController.h"
#import "BSActivityBanner.h"
#import "BSInstallWatcher.h"
#import "BSSettingsViewController.h"
#import "BSAppPageViewController.h"

typedef NS_ENUM(NSInteger, BSSection) {
	BSSectionDownload = 0,
	BSSectionFavorites,
	BSSectionAppStore,
	BSSectionInstalled
};

// App Store araması için en az bu kadar harf gerekir.
static const NSUInteger kBSMinSearchLength = 2;

@interface BSRootViewController () <UISearchResultsUpdating, UISearchBarDelegate>
@property (nonatomic, copy) NSArray<NSDictionary *> *apps;      // @{name, bundleId}
@property (nonatomic, copy) NSArray<NSDictionary *> *filteredApps;
@property (nonatomic, copy) NSSet<NSString *> *installedIds;
@property (nonatomic, copy) NSArray<NSDictionary *> *filteredFavorites;
@property (nonatomic, assign) NSUInteger favoriteVersionCount;
@property (nonatomic, copy) NSArray<NSNumber *> *sections;
@property (nonatomic, strong) UISearchController *searchController;
@property (nonatomic, strong) UIAlertController *progressAlert;

// App Store araması
@property (nonatomic, copy) NSString *storeQuery;               // sonuçları gösterilen arama
@property (nonatomic, copy) NSArray<NSDictionary *> *storeResults;
@property (nonatomic, copy) NSString *storeError;
@property (nonatomic, assign) BOOL storeSearching;
@property (nonatomic, strong) NSURLSessionDataTask *storeTask;
@end

@implementation BSRootViewController

- (instancetype)init
{
	return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad
{
	[super viewDidLoad];
	// Dil, ülke, günlük, yedekler ve kütüphane 1.5'te kendi sekmelerinde (Ayarlar, Kütüphane).
	// Sekmenin adı "Uygulamalar", ekranın başlığı "BaklavaStore".
	self.title = BSL(@"Apps");
	self.navigationItem.title = @"BaklavaStore";
	[self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"Cell"];

	self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
	self.searchController.searchResultsUpdater = self;
	self.searchController.obscuresBackgroundDuringPresentation = NO;
	self.searchController.searchBar.placeholder = BSL(@"Search apps and the App Store");
	self.searchController.searchBar.delegate = self;
	self.navigationItem.searchController = self.searchController;
	self.definesPresentationContext = YES;

	self.refreshControl = [UIRefreshControl new];
	[self.refreshControl addTarget:self action:@selector(reloadApps) forControlEvents:UIControlEventValueChanged];

	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reloadApps) name:UIApplicationWillEnterForegroundNotification object:nil];
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(favoritesChanged) name:BSFavoritesDidChangeNotification object:nil];
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(installStateChanged:) name:BSInstallWatcherDidChangeNotification object:nil];
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(storeCountryChanged) name:BSStoreCountryDidChangeNotification object:nil];
	[self reloadApps];
}

- (void)dealloc
{
	[[NSNotificationCenter defaultCenter] removeObserver:self];
}

#pragma mark - Kurulu uygulamalar

- (void)reloadApps
{
	NSMutableArray *list = [NSMutableArray array];
	id workspace = [NSClassFromString(@"LSApplicationWorkspace") defaultWorkspace];

	void (^addProxy)(LSApplicationProxy *) = ^(LSApplicationProxy *proxy) {
		NSString *bundleId = proxy.bundleIdentifier;
		if (bundleId.length == 0 || [bundleId hasPrefix:@"com.apple."]) return;
		[list addObject:@{@"name": proxy.localizedName ?: bundleId, @"bundleId": bundleId}];
	};

	if ([workspace respondsToSelector:@selector(enumerateApplicationsOfType:block:)]) {
		// 0 = kullanıcı uygulamaları
		[workspace enumerateApplicationsOfType:0 block:addProxy];
	} else if ([workspace respondsToSelector:@selector(allInstalledApplications)]) {
		for (LSApplicationProxy *proxy in [workspace allInstalledApplications]) addProxy(proxy);
	}

	[list sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
		return [a[@"name"] localizedCaseInsensitiveCompare:b[@"name"]];
	}];
	self.apps = list;
	self.installedIds = [NSSet setWithArray:[list valueForKey:@"bundleId"]];
	[self applyFilter];
	[self.refreshControl endRefreshing];
	[self refreshUpdateCount];
}

#pragma mark - Kurulum ilerlemesi

// App Store kurulumu ilerledikçe ilgili satırların alt yazısı güncellenir.
- (void)installStateChanged:(NSNotification *)note
{
	NSString *bundleId = note.userInfo[@"bundleId"];
	NSMutableArray *rows = [NSMutableArray array];
	for (NSIndexPath *indexPath in self.tableView.indexPathsForVisibleRows) {
		NSDictionary *app = [self appAtIndexPath:indexPath];
		if ([app[@"bundleId"] isEqualToString:bundleId]) [rows addObject:indexPath];
	}
	// Kurulum bitince (izleme durunca) kurulu uygulamalar listesi yenilenir: yeni uygulama ya da yeni sürüm görünsün.
	if (![BSInstallWatcher statusTextForBundleId:bundleId]) { [self reloadApps]; return; }
	if (rows.count) [self.tableView reconfigureRowsAtIndexPaths:rows];
}

- (NSString *)subtitleForInstalledBundleId:(NSString *)bundleId fallback:(NSString *)fallback
{
	return [BSInstallWatcher statusTextForBundleId:bundleId] ?: fallback;
}

#pragma mark - Güncellemeler

// Arka planda sessiz kontrol: sadece "Güncellemeler (n)" satırı güncellenir.
- (void)refreshUpdateCount
{
	__weak typeof(self) weakSelf = self;
	[BSUpdates checkApps:self.apps completion:^(NSArray<NSDictionary *> *updates, NSString *errorMessage) {
		[weakSelf reloadDownloadSection];
	}];
}

- (void)reloadDownloadSection
{
	for (NSInteger section = 0; section < [self numberOfSectionsInTableView:self.tableView]; section++) {
		if ([self sectionKind:section] != BSSectionDownload) continue;
		[UIView performWithoutAnimation:^{
			[self.tableView reloadSections:[NSIndexSet indexSetWithIndex:section] withRowAnimation:UITableViewRowAnimationNone];
		}];
	}
}

- (void)showUpdates
{
	BSUpdatesViewController *vc = [[BSUpdatesViewController alloc] initWithApps:self.apps];
	__weak typeof(self) weakSelf = self;
	vc.onChange = ^{ [weakSelf reloadDownloadSection]; };
	vc.onUpdate = ^(NSDictionary *u) {
		// App Store yolu; başarısız olursa "Doğrudan kur" önerilir (startDownloadAppId içinde).
		[weakSelf startDownloadForApp:u versionId:0 label:u[@"latest"]];
	};
	vc.onUpdateAll = ^(NSArray<NSDictionary *> *updates) { [weakSelf updateAll:updates]; };
	vc.onChooseVersion = ^(NSDictionary *u, UIView *view) {
		[weakSelf lookupAndChooseVersionForApp:@{@"name": u[@"name"], @"bundleId": u[@"bundleId"]} fromView:view];
	};
	[self.navigationController pushViewController:vc animated:YES];
}

// Güncellemeler sırayla App Store'a gönderilir; sonunda kısa bir özet gösterilir.
- (void)updateAll:(NSArray<NSDictionary *> *)updates
{
	if (!updates.count) return;
	NSMutableArray *failed = [NSMutableArray array];
	__block NSUInteger index = 0;
	__block void (^next)(void);
	__weak __block void (^weakNext)(void);
	next = ^{
		if (index >= updates.count) {
			[self hideProgressThen:^{
				NSString *message = failed.count ? BSLF(@"%lu of %lu requests were sent. These failed:\n%@", (unsigned long)(updates.count - failed.count), (unsigned long)updates.count, [failed componentsJoinedByString:@"\n"])
				                                 : BSLF(@"%lu update requests were sent. You can follow them at the top of the screen and on the home screen.", (unsigned long)updates.count);
				[self showAlert:BSL(@"Update all") message:message];
			}];
			next = nil;
			return;
		}
		NSDictionary *u = updates[index++];
		[self showProgress:BSLF(@"Sending request (%@)…", u[@"name"])];
		[BSStore downloadAppId:[u[@"appId"] longLongValue] versionId:0 completion:^(NSString *errorMessage) {
			if (errorMessage) [failed addObject:[NSString stringWithFormat:@"• %@", u[@"name"]]];
			else [BSInstallWatcher watchBundleId:u[@"bundleId"] name:u[@"name"] artworkURL:u[@"artworkURL"] label:u[@"latest"]];
			void (^go)(void) = weakNext;
			if (go) go();
		}];
	};
	weakNext = next;
	next();
}

- (void)favoritesChanged
{
	[self applyFilter];
}

- (NSString *)currentQuery
{
	return [self.searchController.searchBar.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
}

// Kurulu uygulamaları ve favorileri arama metnine göre süzer, bölümleri yeniden kurar.
- (void)applyFilter
{
	NSString *query = [self currentQuery];
	NSArray *favorites = [BSFavorites favoriteApps];
	if (query.length == 0) {
		self.filteredApps = self.apps;
		self.filteredFavorites = favorites;
	} else {
		NSPredicate *p = [NSPredicate predicateWithFormat:@"name CONTAINS[cd] %@ OR bundleId CONTAINS[cd] %@", query, query];
		self.filteredApps = [self.apps filteredArrayUsingPredicate:p];
		self.filteredFavorites = [favorites filteredArrayUsingPredicate:p];
	}
	self.favoriteVersionCount = query.length == 0 ? [BSFavorites favoriteVersions].count : 0;

	NSMutableArray *sections = [NSMutableArray array];
	if (query.length == 0) [sections addObject:@(BSSectionDownload)];
	if (self.filteredFavorites.count || self.favoriteVersionCount) [sections addObject:@(BSSectionFavorites)];
	if (query.length >= kBSMinSearchLength) [sections addObject:@(BSSectionAppStore)];
	[sections addObject:@(BSSectionInstalled)];
	self.sections = sections;
	[self.tableView reloadData];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController
{
	[self applyFilter];

	// App Store araması: yazmayı bırakınca (0,4 sn) başlar.
	[NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(runStoreSearch) object:nil];
	NSString *query = [self currentQuery];
	if (query.length < kBSMinSearchLength) {
		[self.storeTask cancel];
		self.storeTask = nil;
		self.storeQuery = nil;
		self.storeResults = nil;
		self.storeError = nil;
		self.storeSearching = NO;
		return;
	}
	if (![query isEqualToString:self.storeQuery]) {
		self.storeSearching = YES;
		[self reloadStoreSection];
		[self performSelector:@selector(runStoreSearch) withObject:nil afterDelay:0.4];
	}
}

- (void)searchBarSearchButtonClicked:(UISearchBar *)searchBar
{
	// "Ara" tuşu: beklemeden ara.
	[NSObject cancelPreviousPerformRequestsWithTarget:self selector:@selector(runStoreSearch) object:nil];
	if ([self currentQuery].length >= kBSMinSearchLength) [self runStoreSearch];
	[searchBar resignFirstResponder];
}

- (void)runStoreSearch
{
	NSString *query = [self currentQuery];
	if (query.length < kBSMinSearchLength) return;
	[self.storeTask cancel];
	self.storeSearching = YES;
	self.storeError = nil;
	[self reloadStoreSection];

	__weak typeof(self) weakSelf = self;
	self.storeTask = [BSStore searchAppStore:query completion:^(NSArray<NSDictionary *> *results, NSString *errorMessage) {
		BSRootViewController *me = weakSelf;
		if (!me || ![[me currentQuery] isEqualToString:query]) return;   // bu arada metin değişti
		me.storeTask = nil;
		me.storeSearching = NO;
		me.storeQuery = query;
		me.storeResults = results ?: @[];
		me.storeError = errorMessage;
		[me reloadStoreSection];
	}];
}

- (void)reloadStoreSection
{
	[self.tableView reloadData];
}

#pragma mark - Simgeler

- (UIImage *)iconForBundleId:(NSString *)bundleId artworkURL:(NSString *)artworkURL indexPath:(NSIndexPath *)indexPath
{
	UIImage *icon = [self.installedIds containsObject:bundleId] ? BSInstalledAppIcon(bundleId) : nil;
	if (icon) return icon;
	icon = BSCachedRemoteIcon(artworkURL);
	if (icon) return icon;
	if (artworkURL.length) {
		BSLoadRemoteIcon(artworkURL, ^(UIImage *image) {
			if (!image) return;
			// Hücre hâlâ aynı yerdeyse yenile.
			if ([self.tableView.indexPathsForVisibleRows containsObject:indexPath])
				[self.tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
		});
		return BSPlaceholderIcon();
	}
	return [UIImage systemImageNamed:@"app.dashed"];
}

#pragma mark - Tablo

- (BSSection)sectionKind:(NSInteger)section
{
	return (BSSection)[self.sections[section] integerValue];
}

// App Store bölümünde sonuç yokken gösterilen bilgi satırı
- (BOOL)storeShowsStatusRow
{
	return self.storeSearching || self.storeError || self.storeResults.count == 0;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
	return self.sections.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
	switch ([self sectionKind:section]) {
		case BSSectionDownload:  return 2;   // link/ID ile indir, satın alınanlar (güncellemeler kendi sekmesinde)
		case BSSectionFavorites: return self.filteredFavorites.count + (self.favoriteVersionCount ? 1 : 0);
		case BSSectionAppStore:  return [self storeShowsStatusRow] ? 1 : self.storeResults.count;
		case BSSectionInstalled: return self.filteredApps.count;
	}
	return 0;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
	switch ([self sectionKind:section]) {
		case BSSectionDownload:  return BSL(@"Download");
		case BSSectionFavorites: return BSL(@"Favorites");
		case BSSectionAppStore:  return BSLF(@"App Store (%@)", [BSStore storeCountry].uppercaseString);
		case BSSectionInstalled: return [NSString stringWithFormat:BSL(@"Installed Apps (%lu)"), (unsigned long)self.filteredApps.count];
	}
	return nil;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
	BSSection kind = [self sectionKind:section];
	if (kind == BSSectionAppStore && !self.storeSearching && self.storeResults.count)
		return BSL(@"Paid apps can only be downloaded if this Apple ID has bought them.");
	if (kind != BSSectionDownload) return nil;
	NSString *version = [NSBundle mainBundle].infoDictionary[@"CFBundleShortVersionString"] ?: @"1.0";
	return [NSString stringWithFormat:BSL(@"BaklavaStore v%@\nBased on MuffinStore (Mineek) · GPL-3.0\nApps are downloaded with the Apple ID signed in to the App Store on this device."), version];
}

- (void)configureAppContent:(UIListContentConfiguration *)content
{
	content.imageProperties.maximumSize = CGSizeMake(40, 40);
	content.imageProperties.reservedLayoutSize = CGSizeMake(40, 40);
	content.imageProperties.cornerRadius = 9;
	content.secondaryTextProperties.color = [UIColor secondaryLabelColor];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
	UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Cell" forIndexPath:indexPath];
	UIListContentConfiguration *content = [UIListContentConfiguration subtitleCellConfiguration];
	content.secondaryTextProperties.color = [UIColor secondaryLabelColor];
	cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
	cell.selectionStyle = UITableViewCellSelectionStyleDefault;
	cell.accessoryView = nil;

	switch ([self sectionKind:indexPath.section]) {
		case BSSectionDownload: {
			if (indexPath.row == 2) {
				NSInteger count = [BSUpdates lastCount];
				content.text = count > 0 ? BSLF(@"Updates (%ld)", (long)count) : BSL(@"Updates");
				content.secondaryText = count < 0 ? BSL(@"Check installed apps for newer versions") : (count ? BSL(@"Newer versions are available on the App Store") : BSL(@"All apps are up to date."));
				content.image = [UIImage systemImageNamed:@"arrow.triangle.2.circlepath.circle.fill"];
				if (count > 0) content.imageProperties.tintColor = [UIColor systemOrangeColor];
				break;
			}
			if (indexPath.row == 1) {
				content.text = BSL(@"Purchased Apps");
				content.secondaryText = BSL(@"Apps this Apple ID has downloaded before");
				content.image = [UIImage systemImageNamed:@"bag.fill"];
				break;
			}
			content.text = BSL(@"Download by link or ID");
			content.secondaryText = BSL(@"Enter an App Store link or app ID");
			content.image = [UIImage systemImageNamed:@"arrow.down.circle.fill"];
			content.textProperties.color = [UIColor systemBlueColor];
			cell.accessoryType = UITableViewCellAccessoryNone;
			break;
		}
		case BSSectionFavorites: {
			if (indexPath.row >= (NSInteger)self.filteredFavorites.count) {
				content.text = BSL(@"Favorite Versions");
				content.secondaryText = BSLF(@"%lu versions", (unsigned long)self.favoriteVersionCount);
				content.image = [UIImage systemImageNamed:@"star.square.on.square.fill"];
				content.imageProperties.tintColor = [UIColor systemYellowColor];
				break;
			}
			NSDictionary *app = self.filteredFavorites[indexPath.row];
			BOOL installed = [self.installedIds containsObject:app[@"bundleId"]];
			content.text = app[@"name"] ?: app[@"bundleId"];
			NSString *installedVersion = installed ? [BSBackup installedVersionForBundleId:app[@"bundleId"]] : nil;
			content.secondaryText = [self subtitleForInstalledBundleId:app[@"bundleId"] fallback:installed ? (installedVersion ? BSLF(@"Installed: %@", installedVersion) : app[@"bundleId"]) : BSLF(@"Not installed · %@", app[@"bundleId"])];
			content.image = [self iconForBundleId:app[@"bundleId"] artworkURL:app[@"artworkURL"] indexPath:indexPath];
			[self configureAppContent:content];
			if (installed) cell.accessoryView = [self openButtonForBundleId:app[@"bundleId"]];
			break;
		}
		case BSSectionAppStore: {
			if ([self storeShowsStatusRow]) {
				cell.accessoryType = UITableViewCellAccessoryNone;
				cell.selectionStyle = self.storeError ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
				content.textProperties.color = [UIColor secondaryLabelColor];
				if (self.storeSearching) {
					content.text = BSL(@"Searching the App Store…");
					UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
					[spinner startAnimating];
					cell.accessoryView = spinner;
				} else if (self.storeError) {
					content.text = BSL(@"Search failed. Tap to try again.");
					content.secondaryText = self.storeError;
				} else {
					content.text = BSL(@"No results on the App Store.");
				}
				break;
			}
			NSDictionary *app = self.storeResults[indexPath.row];
			content.text = app[@"name"];
			NSMutableArray *details = [NSMutableArray array];
			if ([self.installedIds containsObject:app[@"bundleId"]]) [details addObject:BSL(@"Installed")];
			if (app[@"seller"]) [details addObject:app[@"seller"]];
			if (app[@"version"]) [details addObject:[@"v" stringByAppendingString:app[@"version"]]];
			if ([app[@"paid"] boolValue]) [details addObject:app[@"price"] ?: BSL(@"Paid")];
			content.secondaryText = [self subtitleForInstalledBundleId:app[@"bundleId"] fallback:[details componentsJoinedByString:@" · "]];
			content.secondaryTextProperties.numberOfLines = 1;
			content.image = [self iconForBundleId:app[@"bundleId"] artworkURL:app[@"artworkURL"] indexPath:indexPath];
			[self configureAppContent:content];
			break;
		}
		case BSSectionInstalled: {
			NSDictionary *app = self.filteredApps[indexPath.row];
			content.text = app[@"name"];
			NSString *installed = [BSBackup installedVersionForBundleId:app[@"bundleId"]];
			content.secondaryText = [self subtitleForInstalledBundleId:app[@"bundleId"] fallback:installed ? BSLF(@"Installed: %@", installed) : app[@"bundleId"]];
			content.image = [self iconForBundleId:app[@"bundleId"] artworkURL:nil indexPath:indexPath];
			[self configureAppContent:content];
			cell.accessoryView = [self openButtonForBundleId:app[@"bundleId"]];
			break;
		}
	}
	cell.contentConfiguration = content;
	return cell;
}

// Satırdaki uygulama (favori, App Store sonucu ya da kurulu uygulama); yoksa nil
- (NSDictionary *)appAtIndexPath:(NSIndexPath *)indexPath
{
	switch ([self sectionKind:indexPath.section]) {
		case BSSectionFavorites:
			return indexPath.row < (NSInteger)self.filteredFavorites.count ? self.filteredFavorites[indexPath.row] : nil;
		case BSSectionAppStore:
			return [self storeShowsStatusRow] ? nil : self.storeResults[indexPath.row];
		case BSSectionInstalled:
			return self.filteredApps[indexPath.row];
		default:
			return nil;
	}
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
	[tableView deselectRowAtIndexPath:indexPath animated:YES];
	UIView *cellView = [tableView cellForRowAtIndexPath:indexPath];
	BSSection kind = [self sectionKind:indexPath.section];

	if (kind == BSSectionDownload) {
		if (indexPath.row == 1) [self showPurchases];
		else [self promptForLink];
		return;
	}
	if (kind == BSSectionFavorites && indexPath.row >= (NSInteger)self.filteredFavorites.count) {
		[self.navigationController pushViewController:[BSFavoriteVersionsViewController new] animated:YES];
		return;
	}
	if (kind == BSSectionAppStore && [self storeShowsStatusRow]) {
		if (self.storeError) [self runStoreSearch];
		return;
	}

	NSDictionary *app = [self appAtIndexPath:indexPath];
	if (!app) return;
	(void)cellView;
	// 1.5: her uygulama (kurulu, favori, App Store sonucu) kendi sayfasında açılır.
	[self showPageForApp:app];
}

- (void)showPageForApp:(NSDictionary *)app
{
	if (self.searchController.isActive) [self.searchController.searchBar resignFirstResponder];
	BSAppPageViewController *page = [[BSAppPageViewController alloc] initWithApp:app host:self];
	[self.navigationController pushViewController:page animated:YES];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView leadingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath
{
	NSDictionary *app = [self appAtIndexPath:indexPath];
	if (!app) return nil;
	BOOL favorite = [BSFavorites isFavoriteApp:app[@"bundleId"]];
	UIContextualAction *action = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
	                                                                     title:favorite ? BSL(@"Unfavorite") : BSL(@"Favorite")
	                                                                   handler:^(UIContextualAction *a, UIView *view, void (^done)(BOOL)) {
		done(YES);
		// Tablo kaydırma animasyonu bitince güncellensin.
		dispatch_async(dispatch_get_main_queue(), ^{ [self toggleFavoriteApp:app]; });
	}];
	action.image = [UIImage systemImageNamed:favorite ? @"star.slash" : @"star.fill"];
	action.backgroundColor = favorite ? [UIColor systemGrayColor] : [UIColor systemYellowColor];
	UISwipeActionsConfiguration *config = [UISwipeActionsConfiguration configurationWithActions:@[action]];
	config.performsFirstActionWithFullSwipe = YES;
	return config;
}

#pragma mark - Favoriler

- (void)toggleFavoriteApp:(NSDictionary *)app
{
	NSString *bundleId = app[@"bundleId"];
	if (bundleId.length == 0) return;
	if ([BSFavorites isFavoriteApp:bundleId]) {
		[BSFavorites removeFavoriteApp:bundleId];
	} else {
		[BSFavorites addFavoriteApp:app];
		// Kurulu uygulamanın App Store bilgisi (ID, simge) sonradan doldurulur;
		// böylece uygulama silinse bile favorilerden indirilebilir.
		if (!app[@"appId"]) {
			[BSStore lookupAppForBundleId:bundleId completion:^(NSDictionary *info, NSString *errorMessage) {
				if (info) [BSFavorites updateFavoriteApp:bundleId withInfo:info];
			}];
		}
	}
	UIImpactFeedbackGenerator *haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
	[haptic impactOccurred];
}

- (UIAlertAction *)favoriteActionForApp:(NSDictionary *)app
{
	BOOL favorite = [BSFavorites isFavoriteApp:app[@"bundleId"]];
	return [UIAlertAction actionWithTitle:favorite ? BSL(@"Remove from Favorites") : BSL(@"Add to Favorites")
	                                style:UIAlertActionStyleDefault
	                              handler:^(UIAlertAction *a) { [self toggleFavoriteApp:app]; }];
}

// App Store sonucu ya da kurulu olmayan favori için menü
- (void)showStoreActionsForApp:(NSDictionary *)app fromView:(UIView *)view
{
	long long appId = [app[@"appId"] respondsToSelector:@selector(longLongValue)] ? [app[@"appId"] longLongValue] : 0;
	if (appId <= 0) {
		// Favoride ID yoksa önce App Store'da bul.
		[self showProgress:BSL(@"Looking up the app on the App Store…")];
		[BSStore lookupAppForBundleId:app[@"bundleId"] completion:^(NSDictionary *info, NSString *errorMessage) {
			[self hideProgressThen:^{
				if (!info) { [self showAlert:BSL(@"Error") message:errorMessage]; return; }
				if ([BSFavorites isFavoriteApp:app[@"bundleId"]]) [BSFavorites updateFavoriteApp:app[@"bundleId"] withInfo:info];
				NSMutableDictionary *merged = [app mutableCopy];
				[merged addEntriesFromDictionary:info];
				[self showStoreActionsForApp:merged fromView:view];
			}];
		}];
		return;
	}
	[self chooseVersionForApp:app fromView:view];
}

#pragma mark - Uygulama işlemleri

- (void)showActionsForApp:(NSDictionary *)app fromView:(UIView *)view
{
	NSString *bundleId = app[@"bundleId"];
	NSString *version = [BSBackup installedVersionForBundleId:bundleId];
	NSString *message = version ? [NSString stringWithFormat:BSL(@"Installed version: %@"), version] : bundleId;
	NSUInteger backupCount = [[BSBackup allBackups] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"bundleId == %@", bundleId]].count;
	NSUInteger cachedCount = [BSAppManager cachedIPACountForBundleId:bundleId];

	UIAlertController *sheet = [UIAlertController alertControllerWithTitle:app[@"name"] message:message preferredStyle:UIAlertControllerStyleActionSheet];
	[sheet addAction:[UIAlertAction actionWithTitle:BSL(@"Open") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		if (![BSAppManager openBundleId:bundleId]) [self showAlert:BSL(@"Couldn't open the app") message:bundleId];
	}]];
	[sheet addAction:[UIAlertAction actionWithTitle:BSL(@"Upgrade / Downgrade") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		[self lookupAndChooseVersionForApp:app fromView:view];
	}]];
	[sheet addAction:[UIAlertAction actionWithTitle:BSL(@"Back up data") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		[self backupApp:app];
	}]];
	NSString *backupsTitle = backupCount ? [NSString stringWithFormat:BSL(@"Show backups (%lu)"), (unsigned long)backupCount] : BSL(@"Manage backups");
	[sheet addAction:[UIAlertAction actionWithTitle:backupsTitle style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		BSBackupsViewController *vc = [[BSBackupsViewController alloc] initWithBundleId:bundleId];
		[self.navigationController pushViewController:vc animated:YES];
	}]];
	[sheet addAction:[UIAlertAction actionWithTitle:BSL(@"Export as IPA") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		[self chooseIPAExportForApp:app fromView:view];
	}]];
	[sheet addAction:[self favoriteActionForApp:app]];
	[sheet addAction:[UIAlertAction actionWithTitle:BSL(@"Clear all app data") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
		[self confirmClearDataForApp:app];
	}]];
	if (cachedCount > 0) {
		[sheet addAction:[UIAlertAction actionWithTitle:BSLF(@"Delete saved IPAs (%lu)", (unsigned long)cachedCount) style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
			[self confirmDeleteCachedIPAsForApp:app count:cachedCount];
		}]];
	}
	[sheet addAction:[UIAlertAction actionWithTitle:BSL(@"Delete app") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
		[self confirmUninstallApp:app];
	}]];
	[sheet addAction:[UIAlertAction actionWithTitle:BSL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
	sheet.popoverPresentationController.sourceView = view ?: self.view;
	sheet.popoverPresentationController.sourceRect = view ? view.bounds : CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
	[[self topPresenter] presentViewController:sheet animated:YES completion:nil];
}

#pragma mark - Uygulama yönetimi (aç, temizle, sil)

// Geri alınamaz işlemlerden önce: "Önce yedekle" seçeneği de sunulur.
- (void)confirm:(NSString *)title message:(NSString *)message action:(NSString *)actionTitle app:(NSDictionary *)app then:(void (^)(void))perform
{
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
	if (app) {
		[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Back up first, then continue") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
			[self showProgress:[NSString stringWithFormat:BSL(@"Backing up %@…"), app[@"name"]]];
			[BSBackup backupBundleId:app[@"bundleId"] completion:^(BSBackupInfo *backup, NSString *errorMessage) {
				[self hideProgressThen:^{
					if (errorMessage) { [self showAlert:BSL(@"Backup failed") message:[errorMessage stringByAppendingFormat:@"\n\n%@", BSL(@"Nothing was deleted.")]]; return; }
					perform();
				}];
			}];
		}]];
	}
	[alert addAction:[UIAlertAction actionWithTitle:actionTitle style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) { perform(); }]];
	[[self topPresenter] presentViewController:alert animated:YES completion:nil];
}

- (void)confirmClearDataForApp:(NSDictionary *)app
{
	NSString *bundleId = app[@"bundleId"];
	[self confirm:BSL(@"Clear all app data?") message:BSLF(@"All data of %@ (saves, settings, logins) will be deleted. The app stays installed. This can't be undone.", app[@"name"])
	       action:BSL(@"Clear data") app:app then:^{
		[self showProgress:BSL(@"Clearing data…")];
		[BSAppManager clearDataForBundleId:bundleId completion:^(NSString *errorMessage) {
			[self hideProgressThen:^{
				if (errorMessage) [self showAlert:BSL(@"Couldn't clear all data") message:errorMessage];
				else [self showAlert:BSL(@"Data cleared") message:BSLF(@"%@ will start fresh the next time it opens. If it is open now, close it from the app switcher first.", app[@"name"])];
			}];
		}];
	}];
}

- (void)confirmDeleteCachedIPAsForApp:(NSDictionary *)app count:(NSUInteger)count
{
	[self confirm:BSL(@"Delete saved IPAs?") message:BSLF(@"%lu IPA files of %@ in the IPA Library will be deleted. The installed app isn't affected.", (unsigned long)count, app[@"name"])
	       action:BSL(@"Delete") app:nil then:^{
		NSUInteger deleted = [BSAppManager deleteCachedIPAsForBundleId:app[@"bundleId"]];
		[self showAlert:BSL(@"Deleted") message:BSLF(@"%lu IPA files were deleted.", (unsigned long)deleted)];
	}];
}

- (void)confirmUninstallApp:(NSDictionary *)app
{
	NSString *bundleId = app[@"bundleId"];
	[self confirm:BSLF(@"Delete %@?", app[@"name"]) message:BSL(@"The app and all its data will be deleted. You can back up its data first and restore it after installing another version.")
	       action:BSL(@"Delete app") app:app then:^{
		[self showProgress:BSL(@"Deleting the app…")];
		[BSAppManager uninstallBundleId:bundleId completion:^(NSString *errorMessage) {
			[self hideProgressThen:^{
				if (errorMessage) { [self showAlert:BSL(@"Couldn't delete the app") message:errorMessage]; return; }
				[self reloadApps];
			}];
		}];
	}];
}

// Satırdaki "AÇ" düğmesi
- (UIButton *)openButtonForBundleId:(NSString *)bundleId
{
	UIButtonConfiguration *config = [UIButtonConfiguration grayButtonConfiguration];
	config.title = BSL(@"OPEN");
	config.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
	config.contentInsets = NSDirectionalEdgeInsetsMake(5, 14, 5, 14);
	config.titleTextAttributesTransformer = ^NSDictionary *(NSDictionary *attributes) {
		NSMutableDictionary *a = [attributes mutableCopy];
		a[NSFontAttributeName] = [UIFont systemFontOfSize:15 weight:UIFontWeightBold];
		return a;
	};
	UIButton *button = [UIButton buttonWithConfiguration:config primaryAction:[UIAction actionWithHandler:^(UIAction *a) {
		if (![BSAppManager openBundleId:bundleId]) [self showAlert:BSL(@"Couldn't open the app") message:bundleId];
	}]];
	[button sizeToFit];
	return button;
}

- (void)lookupAndChooseVersionForApp:(NSDictionary *)app fromView:(UIView *)view
{
	[self showProgress:BSL(@"Looking up the app on the App Store…")];
	[BSStore lookupAppForBundleId:app[@"bundleId"] completion:^(NSDictionary *info, NSString *errorMessage) {
		[self hideProgressThen:^{
			if (!info) {
				// Sunucuya ulaşılamadıysa ID'yi cihazdaki iTunesMetadata.plist'ten al ve devam et.
				long long localId = [BSStore installedAppIdForBundleId:app[@"bundleId"]];
				if (localId <= 0) { [self showAlert:BSL(@"Error") message:errorMessage]; return; }
				NSMutableDictionary *local = [app mutableCopy];
				local[@"appId"] = @(localId);
				[self chooseVersionForApp:local fromView:view];
				return;
			}
			if ([BSFavorites isFavoriteApp:app[@"bundleId"]]) [BSFavorites updateFavoriteApp:app[@"bundleId"] withInfo:info];
			NSMutableDictionary *merged = [info mutableCopy];
			merged[@"name"] = app[@"name"] ?: info[@"name"];   // cihazdaki ad
			[self chooseVersionForApp:merged fromView:view];
		}];
	}];
}

- (void)backupApp:(NSDictionary *)app
{
	[self showProgress:[NSString stringWithFormat:BSL(@"Backing up %@…"), app[@"name"]]];
	[BSBackup backupBundleId:app[@"bundleId"] completion:^(BSBackupInfo *backup, NSString *errorMessage) {
		[self hideProgressThen:^{
			if (errorMessage) { [self showAlert:BSL(@"Backup failed") message:errorMessage]; return; }
			NSString *size = [NSByteCountFormatter stringFromByteCount:(long long)backup.size countStyle:NSByteCountFormatterCountStyleFile];
			NSString *msg = [NSString stringWithFormat:BSL(@"%@ data backed up (%@%@)."), backup.name, size,
			                 backup.version ? [NSString stringWithFormat:@", v%@", backup.version] : @""];
			UIAlertController *alert = [UIAlertController alertControllerWithTitle:BSL(@"Backup complete") message:msg preferredStyle:UIAlertControllerStyleAlert];
			[alert addAction:[UIAlertAction actionWithTitle:BSL(@"OK") style:UIAlertActionStyleCancel handler:nil]];
			[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Show backups") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
				[self.navigationController pushViewController:[[BSBackupsViewController alloc] initWithBundleId:backup.bundleId] animated:YES];
			}]];
			[[self topPresenter] presentViewController:alert animated:YES completion:nil];
		}];
	}];
}

#pragma mark - IPA dışa aktarma

- (void)chooseIPAExportForApp:(NSDictionary *)app fromView:(UIView *)view
{
	NSString *msg = BSL(@"The IPA is saved to the Documents/BaklavaStore/IPAs folder.\n\nApp Store apps are encrypted; the IPA only works on devices signed in with this Apple ID.\n\nIf you choose \"Remove personal info\", your Apple ID email and name are removed from iTunesMetadata.plist.");
	UIAlertController *sheet = [UIAlertController alertControllerWithTitle:BSL(@"Export as IPA") message:msg preferredStyle:UIAlertControllerStyleActionSheet];
	[sheet addAction:[UIAlertAction actionWithTitle:BSL(@"Full IPA (for my own use)") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		[self exportIPAForApp:app strip:NO];
	}]];
	[sheet addAction:[UIAlertAction actionWithTitle:BSL(@"Remove personal info") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		[self exportIPAForApp:app strip:YES];
	}]];
	[sheet addAction:[UIAlertAction actionWithTitle:BSL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
	sheet.popoverPresentationController.sourceView = view.window ? view : self.view;
	sheet.popoverPresentationController.sourceRect = view.window ? view.bounds : CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
	[[self topPresenter] presentViewController:sheet animated:YES completion:nil];
}

- (void)exportIPAForApp:(NSDictionary *)app strip:(BOOL)strip
{
	NSString *name = app[@"name"];
	[self showProgress:[NSString stringWithFormat:BSL(@"Packaging %@…"), name]];
	[BSIPAExport exportBundleId:app[@"bundleId"] stripPersonalInfo:strip progress:^(double fraction) {
		[self showProgress:[NSString stringWithFormat:BSL(@"Packaging %@… %d%%"), name, (int)(fraction * 100)]];
	} completion:^(NSURL *ipaURL, unsigned long long size, BSEncryptionState encryption, NSString *errorMessage) {
		[self hideProgressThen:^{
			if (errorMessage) { [self showAlert:BSL(@"Export failed") message:errorMessage]; return; }
			NSString *sizeText = [NSByteCountFormatter stringFromByteCount:(long long)size countStyle:NSByteCountFormatterCountStyleFile];
			NSString *state = encryption == BSEncryptionFairPlay ? BSL(@"🔒 Encrypted: only works with this Apple ID.")
			                : encryption == BSEncryptionNone ? BSL(@"🔓 Not encrypted.")
			                : BSL(@"Couldn't determine encryption.");
			NSString *msg = [NSString stringWithFormat:BSL(@"%@ (%@)\n%@\n\nLocation: Documents/BaklavaStore/IPAs"), ipaURL.lastPathComponent, sizeText, state];
			UIAlertController *alert = [UIAlertController alertControllerWithTitle:BSL(@"IPA ready") message:msg preferredStyle:UIAlertControllerStyleAlert];
			[alert addAction:[UIAlertAction actionWithTitle:BSL(@"OK") style:UIAlertActionStyleCancel handler:nil]];
			[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Open Library") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
				[self showLibrary];
			}]];
			[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Share") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
				UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[ipaURL] applicationActivities:nil];
				share.popoverPresentationController.sourceView = self.view;
				share.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
				share.popoverPresentationController.permittedArrowDirections = 0;
				[[self topPresenter] presentViewController:share animated:YES completion:nil];
			}]];
			[[self topPresenter] presentViewController:alert animated:YES completion:nil];
		}];
	}];
}

- (void)showLibrary
{
	// Sekmeli düzende Kütüphane kendi sekmesinde (3.); sekme yoksa eskisi gibi açılır.
	UITabBarController *tabs = self.tabBarController;
	if (tabs.viewControllers.count > 2) {
		[tabs dismissViewControllerAnimated:YES completion:nil];
		tabs.selectedIndex = 2;
		return;
	}
	[self.navigationController pushViewController:[BSLibraryViewController new] animated:YES];
}

#pragma mark - Dil

- (UIBarButtonItem *)languageButton
{
	NSString *chosen = [BSLocalization preferredLanguage];
	NSMutableArray *actions = [NSMutableArray array];
	UIAction *automatic = [UIAction actionWithTitle:BSL(@"Automatic (device language)") image:nil identifier:nil handler:^(UIAction *a) {
		[BSLocalization setPreferredLanguage:nil];
	}];
	automatic.state = chosen ? UIMenuElementStateOff : UIMenuElementStateOn;
	[actions addObject:automatic];
	for (NSString *lang in [BSLocalization availableLanguages]) {
		UIAction *a = [UIAction actionWithTitle:[BSLocalization displayNameForLanguage:lang] image:nil identifier:nil handler:^(UIAction *action) {
			[BSLocalization setPreferredLanguage:lang];
		}];
		a.state = [chosen isEqualToString:lang] ? UIMenuElementStateOn : UIMenuElementStateOff;
		[actions addObject:a];
	}
	UIMenu *languageMenu = [UIMenu menuWithTitle:BSL(@"Language") image:[UIImage systemImageNamed:@"character.bubble"] identifier:nil options:0 children:actions];
	UIMenu *menu = [UIMenu menuWithTitle:@"" children:@[languageMenu, [self storeCountryMenu]]];
	UIBarButtonItem *item = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"globe"] menu:menu];
	item.accessibilityLabel = BSL(@"Language and App Store country");
	return item;
}

#pragma mark - Mağaza ülkesi

// Arama, uygulama bilgileri ve simgeler bu ülkenin App Store'undan gelir (Türkiye'de olmayan uygulamalar için).
- (UIMenu *)storeCountryMenu
{
	NSString *chosen = [BSStore preferredStoreCountry];
	NSLocale *locale = [NSLocale localeWithLocaleIdentifier:[BSLocalization currentLanguage]];
	NSString *deviceCountry = [[NSLocale currentLocale] objectForKey:NSLocaleCountryCode] ?: @"US";
	NSString *deviceName = [locale displayNameForKey:NSLocaleCountryCode value:deviceCountry] ?: deviceCountry;
	__weak typeof(self) weakSelf = self;
	NSMutableArray *actions = [NSMutableArray array];
	UIAction *automatic = [UIAction actionWithTitle:BSLF(@"Automatic (%@)", deviceName) image:nil identifier:nil handler:^(UIAction *a) {
		[weakSelf chooseStoreCountry:nil];
	}];
	automatic.state = chosen ? UIMenuElementStateOff : UIMenuElementStateOn;
	[actions addObject:automatic];
	NSMutableArray *countries = [NSMutableArray array];
	for (NSString *code in [BSStore selectableStoreCountries]) {
		NSString *name = [locale displayNameForKey:NSLocaleCountryCode value:code.uppercaseString] ?: code.uppercaseString;
		UIAction *a = [UIAction actionWithTitle:[NSString stringWithFormat:@"%@ (%@)", name, code.uppercaseString] image:nil identifier:nil handler:^(UIAction *action) {
			[weakSelf chooseStoreCountry:code];
		}];
		a.state = [chosen isEqualToString:code] ? UIMenuElementStateOn : UIMenuElementStateOff;
		[countries addObject:a];
	}
	[countries sortUsingComparator:^NSComparisonResult(UIAction *x, UIAction *y) { return [x.title localizedCaseInsensitiveCompare:y.title]; }];
	[actions addObjectsFromArray:countries];
	NSString *title = chosen ? BSLF(@"App Store country: %@", chosen.uppercaseString) : BSL(@"App Store country");
	return [UIMenu menuWithTitle:title image:[UIImage systemImageNamed:@"flag"] identifier:nil options:0 children:actions];
}

- (void)chooseStoreCountry:(NSString *)code
{
	[BSStore setPreferredStoreCountry:code];
	[self storeCountryChanged];
}

- (void)storeCountryChanged
{
	// Gösterilen arama sonuçları yeni ülkenin mağazasından tekrar alınsın.
	self.storeQuery = nil;
	[self updateSearchResultsForSearchController:self.searchController];
}

#pragma mark - Günlük (log)

- (UIBarButtonItem *)logButton
{
	UIBarButtonItem *item = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"doc.text.magnifyingglass"] menu:nil];
	__weak typeof(self) weakSelf = self;
	__weak UIBarButtonItem *weakItem = item;
	UIAction *share = [UIAction actionWithTitle:BSL(@"Share log") image:[UIImage systemImageNamed:@"square.and.arrow.up"] identifier:nil handler:^(UIAction *a) {
		[weakSelf shareLogFrom:weakItem];
	}];
	UIAction *clear = [UIAction actionWithTitle:BSL(@"Clear log") image:[UIImage systemImageNamed:@"trash"] identifier:nil handler:^(UIAction *a) {
		[weakSelf confirmClearLog];
	}];
	clear.attributes = UIMenuElementAttributesDestructive;
	item.menu = [UIMenu menuWithTitle:BSL(@"Log (BaklavaStore-log.txt)") children:@[share, clear]];
	item.accessibilityLabel = BSL(@"Log");
	return item;
}

- (void)shareLogFrom:(UIBarButtonItem *)item
{
	NSString *path = [BSiTunesVersions prepareLogForSharing];
	if (!path) {
		[self showAlert:BSL(@"Couldn't share the log") message:BSL(@"The log file couldn't be prepared.")];
		return;
	}
	UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:path]] applicationActivities:nil];
	share.popoverPresentationController.barButtonItem = item;
	[self presentViewController:share animated:YES completion:nil];
}

- (void)confirmClearLog
{
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:BSL(@"Clear the log?")
	                                                               message:BSL(@"All records in BaklavaStore-log.txt will be deleted. If you are reporting a problem, share the log first.")
	                                                        preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
	[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Clear") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
		[BSiTunesVersions clearLog];
	}]];
	[self presentViewController:alert animated:YES completion:nil];
}

- (void)showPurchases
{
	BSPurchasesViewController *vc = [BSPurchasesViewController new];
	__weak typeof(self) weakSelf = self;
	vc.onSelect = ^(NSDictionary *app, UIView *sourceView) {
		BSRootViewController *me = weakSelf;
		if (!me) return;
		// Satın alınan uygulama da kendi sayfasında açılır (Satın Alınanlar ekranının üstüne).
		[me showPageForApp:app];
	};
	[self.navigationController pushViewController:vc animated:YES];
}

- (void)showBackups
{
	[self.navigationController pushViewController:[[BSBackupsViewController alloc] initWithBundleId:nil] animated:YES];
}

#pragma mark - Akış

- (void)promptForLink
{
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:BSL(@"App") message:BSL(@"Enter the App Store link or app ID") preferredStyle:UIAlertControllerStyleAlert];
	[alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
		tf.placeholder = @"https://apps.apple.com/app/id123456789";
		tf.clearButtonMode = UITextFieldViewModeWhileEditing;
		tf.autocorrectionType = UITextAutocorrectionTypeNo;
		tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
	}];
	[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
	[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Continue") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
		long long appId = [BSStore appIdFromLink:alert.textFields.firstObject.text];
		if (appId <= 0) [self showAlert:BSL(@"Invalid link") message:BSL(@"The link doesn't contain an \"/id123456\" part.")];
		else [self lookupAndChooseVersionForAppId:appId];
	}]];
	[[self topPresenter] presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Seçilen sürüm: kur ya da IPA olarak indir

- (void)chooseActionForApp:(NSDictionary *)app versionId:(long long)versionId version:(NSString *)version
{
	long long appId = [app[@"appId"] longLongValue];
	NSString *label = version ?: BSL(@"selected version");
	NSString *title = app[@"name"] ? [NSString stringWithFormat:@"%@ %@", app[@"name"], label] : label;

	// Sürüm eski imzalıysa (iOS 15+) kullanıcı baştan bilsin
	NSDictionary *info = versionId > 0 ? [BSiTunesVersions cachedInfoForAppId:appId versionId:versionId] : nil;
	BOOL oldSignature = [info[@"sigChecked"] boolValue] && ![info[@"sigModern"] boolValue] && [NSProcessInfo processInfo].operatingSystemVersion.majorVersion >= 15;
	BSAppSyncState appSync = [BSAppSync state];
	BOOL appSyncUsable = appSync == BSAppSyncStateReady || appSync == BSAppSyncStateNeedsRespring;
	BSInstallMethod preferred = [BSInstaller defaultMethod];
	// Kurulu sürümden eskiye geçiliyorsa: önce veri yedeği, gerekirse sil → kur → geri yükle
	NSString *bundleId = app[@"bundleId"];
	NSString *installedVersion = [bundleId length] ? [BSBackup installedVersionForBundleId:bundleId] : nil;
	BOOL downgrade = installedVersion.length && version.length && [version compare:installedVersion options:NSNumericSearch] == NSOrderedAscending;
	BOOL safe = downgrade && [BSInstaller safeDowngrade];

	NSMutableArray *lines = [NSMutableArray arrayWithObject:[NSString stringWithFormat:@"ID: %lld", versionId]];
	if (safe) [lines addObject:BSLF(@"↓ Installed: %@ → %@. BaklavaStore backs up the app's data first. If installd refuses the older version, it deletes the app, installs this version and restores the data.", installedVersion, version)];
	else if (downgrade) [lines addObject:BSLF(@"↓ Installed: %@ → %@. Safe downgrade is off in Settings, so no backup is taken.", installedVersion, version)];
	if (oldSignature) [lines addObject:BSL(@"⚠️ This version has an old code signature. iOS 15 and later won't install it with the App Store or installd; with AppSync it may install but won't open.")];
	[lines addObject:BSL(@"App Store: Apple's own way, progress also shows on the home screen.\ninstalld: downloads the IPA (kept in the Library) and installs it.\nAppSync: like installd, with the signature check skipped (jailbreak only).")];
	UIAlertController *sheet = [UIAlertController alertControllerWithTitle:title message:[lines componentsJoinedByString:@"\n\n"] preferredStyle:UIAlertControllerStyleActionSheet];

	NSString *(^mark)(BSInstallMethod, NSString *) = ^NSString *(BSInstallMethod m, NSString *t) {
		return m == preferred ? [t stringByAppendingFormat:@" · %@", BSL(@"default")] : t;
	};
	void (^install)(BSInstallMethod) = ^(BSInstallMethod m) {
		if (safe) { [self safelyDowngradeApp:app versionId:versionId version:version method:m]; return; }
		if (m == BSInstallMethodAppStore) [self startDownloadForApp:app versionId:versionId label:label];
		else [self downloadIPAForApp:app versionId:versionId version:version thenInstall:YES method:m];
	};
	UIAlertAction *viaStore = [UIAlertAction actionWithTitle:mark(BSInstallMethodAppStore, BSL(@"Install with the App Store")) style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		install(BSInstallMethodAppStore);
	}];
	UIAlertAction *viaInstalld = [UIAlertAction actionWithTitle:mark(BSInstallMethodInstalld, BSL(@"Install with installd (IPA)")) style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		install(BSInstallMethodInstalld);
	}];
	NSString *appSyncTitle = appSyncUsable ? mark(BSInstallMethodAppSync, BSL(@"Install with AppSync Unified"))
		: [NSString stringWithFormat:@"AppSync Unified · %@", [BSAppSync stateTitle]];
	UIAlertAction *viaAppSync = [UIAlertAction actionWithTitle:appSyncTitle style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		void (^go)(void) = ^{ install(BSInstallMethodAppSync); };
		if (!oldSignature) { go(); return; }
		UIAlertController *warn = [UIAlertController alertControllerWithTitle:BSL(@"It probably won't open")
			message:BSL(@"AppSync skips installd's check, so this old-signature version may install. But iOS checks the signature again when the app opens, and Apple's encrypted App Store files can't be re-signed, so it will most likely crash at launch.")
			preferredStyle:UIAlertControllerStyleAlert];
		[warn addAction:[UIAlertAction actionWithTitle:BSL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
		[warn addAction:[UIAlertAction actionWithTitle:BSL(@"Install anyway") style:UIAlertActionStyleDefault handler:^(UIAlertAction *b) { go(); }]];
		[[self topPresenter] presentViewController:warn animated:YES completion:nil];
	}];
	viaAppSync.enabled = appSyncUsable;
	// Eski imzalı sürüm App Store ve installd ile kurulamaz: seçenek görünür ama gri
	viaStore.enabled = !oldSignature;
	viaInstalld.enabled = !oldSignature;

	NSArray *ordered = @[viaStore, viaInstalld, viaAppSync];
	if (preferred == BSInstallMethodInstalld) ordered = @[viaInstalld, viaStore, viaAppSync];
	else if (preferred == BSInstallMethodAppSync && appSyncUsable) ordered = @[viaAppSync, viaStore, viaInstalld];
	for (UIAlertAction *action in ordered) [sheet addAction:action];
	if (preferred != BSInstallMethodAsk) {
		UIAlertAction *first = ordered.firstObject;
		if (first.enabled) sheet.preferredAction = first;
	}
	[sheet addAction:[UIAlertAction actionWithTitle:BSL(@"Download as IPA") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		[self downloadIPAForApp:app versionId:versionId version:version thenInstall:NO method:BSInstallMethodInstalld];
	}]];
	[sheet addAction:[UIAlertAction actionWithTitle:BSL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
	sheet.popoverPresentationController.sourceView = self.view;
	sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
	sheet.popoverPresentationController.permittedArrowDirections = 0;
	[[self topPresenter] presentViewController:sheet animated:YES completion:nil];
}

- (void)downloadIPAForApp:(NSDictionary *)app versionId:(long long)versionId version:(NSString *)version thenInstall:(BOOL)install
{
	[self downloadIPAForApp:app versionId:versionId version:version thenInstall:install method:BSInstallMethodInstalld];
}

- (void)downloadIPAForApp:(NSDictionary *)app versionId:(long long)versionId version:(NSString *)version thenInstall:(BOOL)install method:(BSInstallMethod)method
{
	[self downloadIPAForApp:app versionId:versionId version:version thenInstall:install method:method backup:nil];
}

- (void)downloadIPAForApp:(NSDictionary *)app versionId:(long long)versionId version:(NSString *)version thenInstall:(BOOL)install method:(BSInstallMethod)method backup:(BSBackupInfo *)backup
{
	if ([BSIPADownloader isDownloading]) {
		[self showAlert:BSL(@"Another download is in progress") message:BSL(@"BaklavaStore downloads one IPA at a time. Wait for it to finish (or cancel it from the card at the top), then try again.")];
		return;
	}
	// Ekranı kaplayan pencere yerine üstte bir kart: indirme sürerken uygulama kullanılabilir.
	NSString *bannerId = @"ipa-download";
	NSString *name = [app[@"name"] length] ? app[@"name"] : [NSString stringWithFormat:@"ID %@", app[@"appId"]];
	NSString *title = version.length ? [NSString stringWithFormat:@"%@ %@", name, version] : name;
	UIImage *icon = BSCachedRemoteIcon(app[@"artworkURL"]) ?: BSInstalledAppIcon(app[@"bundleId"]);
	__block NSString *currentStatus = BSL(@"Asking iTunes for the download…");
	[BSActivityBanner showItem:bannerId title:title detail:currentStatus fraction:-1 icon:icon cancel:^{
		[BSIPADownloader cancel];
	} tap:nil];

	[BSIPADownloader downloadAppId:[app[@"appId"] longLongValue] versionId:versionId name:app[@"name"] version:version status:^(NSString *status) {
		currentStatus = status;
		[BSActivityBanner updateItem:bannerId detail:status fraction:-1];
	} progress:^(long long done, long long total) {
		NSString *doneText = [NSByteCountFormatter stringFromByteCount:done countStyle:NSByteCountFormatterCountStyleFile];
		if (total > 0) {
			NSString *totalText = [NSByteCountFormatter stringFromByteCount:total countStyle:NSByteCountFormatterCountStyleFile];
			[BSActivityBanner updateItem:bannerId detail:[NSString stringWithFormat:@"%d%% · %@ / %@", (int)(done * 100 / total), doneText, totalText] fraction:(double)done / total];
		} else {
			[BSActivityBanner updateItem:bannerId detail:[NSString stringWithFormat:@"%@ · %@", currentStatus, doneText] fraction:-1];
		}
	} completion:^(NSString *ipaPath, NSString *errorMessage) {
		if (!ipaPath) {
			BOOL cancelled = [errorMessage isEqualToString:BSL(@"The download was cancelled.")];
			if (cancelled) { [BSActivityBanner removeItem:bannerId]; return; }
			[BSActivityBanner finishItem:bannerId success:NO detail:BSL(@"Couldn't download the IPA") removeAfter:4 tap:nil];
			[self showAlert:BSL(@"Couldn't download the IPA") message:errorMessage];
			return;
		}
		if (install) {
			[BSActivityBanner removeItem:bannerId];
			[self installIPAAtPath:ipaPath bundleId:app[@"bundleId"] name:app[@"name"] appId:[app[@"appId"] longLongValue] versionId:versionId label:version method:method backup:backup];
			return;
		}
		__weak typeof(self) weakSelf = self;
		[BSActivityBanner finishItem:bannerId success:YES detail:BSL(@"Saved to the IPA Library · Tap to open") removeAfter:8 tap:^{
			[BSActivityBanner removeItem:bannerId];
			[weakSelf showLibrary];
		}];
	}];
}

// Linkle girilen uygulamanın adını ve simgesini bul; bulunamazsa sadece ID ile devam et.
- (void)lookupAndChooseVersionForAppId:(long long)appId
{
	[self showProgress:BSL(@"Looking up the app on the App Store…")];
	[BSStore lookupAppForAppId:appId completion:^(NSDictionary *info, NSString *errorMessage) {
		[self hideProgressThen:^{
			[self chooseVersionForApp:info ?: @{@"appId": @(appId)} fromView:nil];
		}];
	}];
}

// app: appId (zorunlu), name, bundleId, artworkURL, paid, price
- (void)chooseVersionForApp:(NSDictionary *)app fromView:(UIView *)view
{
	long long appId = [app[@"appId"] longLongValue];
	NSString *title = app[@"name"] ?: [NSString stringWithFormat:@"ID %lld", appId];
	NSString *message = BSL(@"Which version do you want to download?");
	if ([app[@"paid"] boolValue])
		message = [message stringByAppendingFormat:@"\n\n%@", BSLF(@"Paid app (%@): it can only be downloaded if this Apple ID has bought it.", app[@"price"] ?: BSL(@"Paid"))];

	UIAlertController *sheet = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleActionSheet];
	[sheet addAction:[UIAlertAction actionWithTitle:BSL(@"Choose from the version list") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		[self showVersionListForApp:app];
	}]];
	[sheet addAction:[UIAlertAction actionWithTitle:BSL(@"Enter version ID manually") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		[self promptVersionIdForAppId:appId];
	}]];
	[sheet addAction:[UIAlertAction actionWithTitle:BSL(@"Download the latest version") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		[self startDownloadForApp:app versionId:0 label:BSL(@"latest version")];
	}]];
	if ([app[@"bundleId"] length] > 0) [sheet addAction:[self favoriteActionForApp:app]];
	[sheet addAction:[UIAlertAction actionWithTitle:BSL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];

	// iPad'de action sheet'in bir kaynağa ihtiyacı var.
	if (view.window) {
		sheet.popoverPresentationController.sourceView = view;
		sheet.popoverPresentationController.sourceRect = view.bounds;
	} else {
		sheet.popoverPresentationController.sourceView = self.view;
		sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
		sheet.popoverPresentationController.permittedArrowDirections = 0;
	}
	[[self topPresenter] presentViewController:sheet animated:YES completion:nil];
}

- (void)showVersionListForApp:(NSDictionary *)app
{
	long long appId = [app[@"appId"] longLongValue];
	[self showProgress:BSL(@"Fetching version list…")];
	[BSStore fetchVersionsForAppId:appId bundleId:app[@"bundleId"] completion:^(NSArray<NSDictionary *> *versions, NSString *sourceNote, NSString *errorMessage) {
		[self hideProgressThen:^{
			if (errorMessage) {
				NSString *message = sourceNote.length ? [NSString stringWithFormat:@"%@\n\n%@", errorMessage, sourceNote] : errorMessage;
				[self showAlert:BSL(@"Couldn't get the list") message:message];
				return;
			}
			BSVersionPickerViewController *picker = [[BSVersionPickerViewController alloc] initWithVersions:versions appInfo:app completion:^(NSDictionary *v) {
				long long versionId = [[NSString stringWithFormat:@"%@", v[@"external_identifier"]] longLongValue];
				NSString *version = v[@"bundle_version"] ? [NSString stringWithFormat:@"%@", v[@"bundle_version"]] : nil;
				[self chooseActionForApp:app versionId:versionId version:version];
			}];
			picker.sourceNote = sourceNote;
			UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:picker];
			UISheetPresentationController *sheet = nav.sheetPresentationController;
			if (sheet) {
				sheet.detents = @[[UISheetPresentationControllerDetent mediumDetent], [UISheetPresentationControllerDetent largeDetent]];
				sheet.prefersGrabberVisible = YES;
			}
			[[self topPresenter] presentViewController:nav animated:YES completion:nil];
		}];
	}];
}

- (void)promptVersionIdForAppId:(long long)appId
{
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:BSL(@"Version ID") message:BSL(@"Enter the ID (external identifier) of the version you want to download") preferredStyle:UIAlertControllerStyleAlert];
	[alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
		tf.placeholder = BSL(@"e.g. 862512345");
		tf.keyboardType = UIKeyboardTypeNumberPad;
	}];
	[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
	[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Download") style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
		long long versionId = [alert.textFields.firstObject.text longLongValue];
		if (versionId <= 0) [self showAlert:BSL(@"Invalid ID") message:BSL(@"The version ID must contain only digits.")];
		else [self startDownloadAppId:appId versionId:versionId label:[NSString stringWithFormat:@"ID %lld", versionId]];
	}]];
	[[self topPresenter] presentViewController:alert animated:YES completion:nil];
}

- (void)startDownloadAppId:(long long)appId versionId:(long long)versionId label:(NSString *)label
{
	[self startDownloadForApp:@{@"appId": @(appId)} versionId:versionId label:label];
}

// app: appId (zorunlu), bundleId/name/artworkURL (biliniyorsa; ilerleme kartında kullanılır)
- (void)startDownloadForApp:(NSDictionary *)app versionId:(long long)versionId label:(NSString *)label
{
	long long appId = [app[@"appId"] longLongValue];
	[self showProgress:[NSString stringWithFormat:BSL(@"Sending request (%@)…"), label]];
	[BSStore downloadAppId:appId versionId:versionId completion:^(NSString *errorMessage) {
		[self hideProgressThen:^{
			if (errorMessage) {
				// App Store yolu olmadıysa (ör. Payment Sheet Failed) IPA indirip installd ile kurmayı öner.
				UIAlertController *alert = [UIAlertController alertControllerWithTitle:BSL(@"Download failed")
				                                                               message:[errorMessage stringByAppendingFormat:@"\n\n%@", BSL(@"You can try installing it directly instead: BaklavaStore downloads the IPA and installs it with installd, without the App Store's payment sheet.")]
				                                                        preferredStyle:UIAlertControllerStyleAlert];
				[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
				[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Install directly") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
					[self downloadIPAForApp:app versionId:versionId version:(versionId > 0 ? label : nil) thenInstall:YES];
				}]];
				[[self topPresenter] presentViewController:alert animated:YES completion:nil];
				return;
			}
			// Uyarı yerine üstte ilerleme kartı: ana ekrandaki indirme BaklavaStore'da da görünür.
			BOOL versionLabel = versionId > 0 && label.length;
			[BSInstallWatcher watchAppId:appId bundleId:app[@"bundleId"] name:app[@"name"] artworkURL:app[@"artworkURL"] label:versionLabel ? label : nil];
		}];
	}];
}

#pragma mark - installd ile kurulum

- (void)installIPAAtPath:(NSString *)path bundleId:(NSString *)bundleId name:(NSString *)name appId:(long long)appId versionId:(long long)versionId label:(NSString *)label
{
	[self installIPAAtPath:path bundleId:bundleId name:name appId:appId versionId:versionId label:label method:BSInstallMethodInstalld];
}

- (void)installIPAAtPath:(NSString *)path bundleId:(NSString *)bundleId name:(NSString *)name appId:(long long)appId versionId:(long long)versionId label:(NSString *)label method:(BSInstallMethod)method
{
	[self installIPAAtPath:path bundleId:bundleId name:name appId:appId versionId:versionId label:label method:method backup:nil];
}

- (void)installIPAAtPath:(NSString *)path bundleId:(NSString *)bundleId name:(NSString *)name appId:(long long)appId versionId:(long long)versionId label:(NSString *)label method:(BSInstallMethod)method backup:(BSBackupInfo *)backup
{
	BOOL viaAppSync = method == BSInstallMethodAppSync;
	if (viaAppSync) [BSiTunesVersions log:@"Kurulum AppSync Unified ile (%@, %@)", path.lastPathComponent, [BSAppSync stateTitle]];
	NSString *bannerId = [@"installd:" stringByAppendingString:path.lastPathComponent];
	NSString *displayName = name.length ? name : path.lastPathComponent;
	NSString *title = label.length ? [NSString stringWithFormat:@"%@ %@", displayName, label] : displayName;
	[BSActivityBanner showItem:bannerId title:title detail:viaAppSync ? BSL(@"Installing with AppSync Unified…") : BSL(@"Installing with installd…") fraction:-1 icon:BSInstalledAppIcon(bundleId) cancel:nil tap:nil];
	[BSInstaller installIPAAtPath:path bundleId:bundleId status:^(NSString *status) {
		[BSActivityBanner updateItem:bannerId detail:status fraction:-1];
	} completion:^(NSString *errorMessage) {
		if (errorMessage) {
			// Güvenli sürüm düşürme: installd eskiyi yeninin üstüne kurmadıysa sil → kur → geri yükle
			if (backup && [BSInstaller isDowngradeRefusal:errorMessage]) {
				[BSiTunesVersions log:@"Sürüm düşürme: installd reddetti, sil → kur → geri yükle (%@)", bundleId];
				[BSActivityBanner removeItem:bannerId];
				[self reinstallIPAAtPath:path bundleId:bundleId title:title method:method backup:backup];
				return;
			}
			[BSActivityBanner finishItem:bannerId success:NO detail:BSL(@"Installation failed") removeAfter:4 tap:nil];
			NSString *message = [errorMessage stringByAppendingFormat:@"\n\n%@", BSLF(@"The IPA is kept in the IPA Library (%@).", path.lastPathComponent)];
			if (backup) message = [message stringByAppendingFormat:@"\n\n%@", BSL(@"The installed app and its data weren't touched. The backup taken before is in Backups.")];
			[self showAlert:BSL(@"Installation failed") message:message];
			return;
		}
		NSString *done = backup ? BSL(@"Installed · data kept · Tap to open") : BSL(@"Installed · Tap to open");
		[BSActivityBanner finishItem:bannerId success:YES detail:done removeAfter:6 tap:^{
			[BSAppManager openBundleId:bundleId];
			[BSActivityBanner removeItem:bannerId];
		}];
		[self reloadApps];
	}];
}

#pragma mark - Güvenli sürüm düşürme (yedekle → kur → gerekirse sil, kur, geri yükle)

- (void)safelyDowngradeApp:(NSDictionary *)app versionId:(long long)versionId version:(NSString *)version method:(BSInstallMethod)method
{
	NSString *bundleId = app[@"bundleId"];
	NSString *name = [app[@"name"] length] ? app[@"name"] : bundleId;
	NSString *title = version.length ? [NSString stringWithFormat:@"%@ %@", name, version] : name;
	NSString *bannerId = [@"downgrade:" stringByAppendingString:bundleId];
	[BSiTunesVersions log:@"Sürüm düşürme başladı: %@ → %@ (%@)", bundleId, version, [BSInstaller titleForMethod:method]];
	[BSActivityBanner showItem:bannerId title:title detail:BSL(@"Backing up the app's data…") fraction:-1 icon:BSInstalledAppIcon(bundleId) cancel:nil tap:nil];
	[BSBackup backupBundleId:bundleId completion:^(BSBackupInfo *backup, NSString *errorMessage) {
		[BSActivityBanner removeItem:bannerId];
		if (!backup) {
			[BSiTunesVersions log:@"Sürüm düşürme: yedek alınamadı: %@", errorMessage];
			UIAlertController *alert = [UIAlertController alertControllerWithTitle:BSL(@"Backup failed")
				message:[errorMessage ?: @"" stringByAppendingFormat:@"\n\n%@", BSL(@"Install without a backup? If the app has to be deleted, its data will be lost.")]
				preferredStyle:UIAlertControllerStyleAlert];
			[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
			[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Install without backup") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
				if (method == BSInstallMethodAppStore) [self startDownloadForApp:app versionId:versionId label:version];
				else [self downloadIPAForApp:app versionId:versionId version:version thenInstall:YES method:method];
			}]];
			[[self topPresenter] presentViewController:alert animated:YES completion:nil];
			return;
		}
		[BSiTunesVersions log:@"Sürüm düşürme: yedek hazır %@", backup.path.lastPathComponent];
		// App Store yolu veriyi kendisi korur; yedek sadece güvence
		if (method == BSInstallMethodAppStore) [self startDownloadForApp:app versionId:versionId label:version];
		else [self downloadIPAForApp:app versionId:versionId version:version thenInstall:YES method:method backup:backup];
	}];
}

- (void)reinstallIPAAtPath:(NSString *)path bundleId:(NSString *)bundleId title:(NSString *)title method:(BSInstallMethod)method backup:(BSBackupInfo *)backup
{
	NSString *bannerId = [@"downgrade:" stringByAppendingString:bundleId];
	UIImage *icon = BSInstalledAppIcon(bundleId);
	void (^fail)(NSString *, NSString *) = ^(NSString *alertTitle, NSString *message) {
		[BSActivityBanner finishItem:bannerId success:NO detail:alertTitle removeAfter:4 tap:nil];
		[self showAlert:alertTitle message:message];
		[self reloadApps];
	};
	[BSActivityBanner showItem:bannerId title:title detail:BSL(@"1/3 · Deleting the installed version…") fraction:-1 icon:icon cancel:nil tap:nil];
	[BSAppManager uninstallBundleId:bundleId completion:^(NSString *uninstallError) {
		if (uninstallError) {
			fail(BSL(@"Downgrade failed"), [uninstallError stringByAppendingFormat:@"\n\n%@", BSL(@"Nothing was changed; the backup is in Backups.")]);
			return;
		}
		[BSActivityBanner showItem:bannerId title:title detail:BSL(@"2/3 · Installing the older version…") fraction:-1 icon:icon cancel:nil tap:nil];
		[BSInstaller installIPAAtPath:path bundleId:bundleId status:^(NSString *status) {
			[BSActivityBanner updateItem:bannerId detail:[@"2/3 · " stringByAppendingString:status] fraction:-1];
		} completion:^(NSString *installError) {
			if (installError) {
				fail(BSL(@"Downgrade failed"), [installError stringByAppendingFormat:@"\n\n%@", BSL(@"The app was deleted but this version couldn't be installed. Its data is safe in Backups: install any version, then restore it from there.")]);
				return;
			}
			[BSActivityBanner showItem:bannerId title:title detail:BSL(@"3/3 · Restoring the app's data…") fraction:-1 icon:icon cancel:nil tap:nil];
			// LaunchServices'in yeni kurulumu (ve veri klasörünü) görmesi için kısa bir bekleme
			dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
				[BSBackup restoreBackup:backup completion:^(NSString *restoreError) {
					if (restoreError) {
						fail(BSL(@"Data couldn't be restored"), [restoreError stringByAppendingFormat:@"\n\n%@", BSL(@"The older version is installed. Open it once, then restore the backup from Backups.")]);
						return;
					}
					[BSiTunesVersions log:@"Sürüm düşürme tamam: %@", bundleId];
					[BSActivityBanner finishItem:bannerId success:YES detail:BSL(@"Downgraded · data restored · Tap to open") removeAfter:8 tap:^{
						[BSAppManager openBundleId:bundleId];
						[BSActivityBanner removeItem:bannerId];
					}];
					[self reloadApps];
				}];
			});
		}];
	}];
}

#pragma mark - Uyarılar

- (void)showAlert:(NSString *)title message:(NSString *)message
{
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:BSL(@"OK") style:UIAlertActionStyleDefault handler:nil]];
	[[self topPresenter] presentViewController:alert animated:YES completion:nil];
}

- (void)showProgress:(NSString *)message
{
	if (self.progressAlert) { self.progressAlert.message = [message stringByAppendingString:@"\n\n"]; return; }
	self.progressAlert = [UIAlertController alertControllerWithTitle:BSL(@"Please wait") message:[message stringByAppendingString:@"\n\n"] preferredStyle:UIAlertControllerStyleAlert];
	UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
	spinner.translatesAutoresizingMaskIntoConstraints = NO;
	[spinner startAnimating];
	[self.progressAlert.view addSubview:spinner];
	[NSLayoutConstraint activateConstraints:@[
		[spinner.centerXAnchor constraintEqualToAnchor:self.progressAlert.view.centerXAnchor],
		[spinner.bottomAnchor constraintEqualToAnchor:self.progressAlert.view.bottomAnchor constant:-16]
	]];
	[[self topPresenter] presentViewController:self.progressAlert animated:YES completion:nil];
}

- (void)hideProgressThen:(void (^)(void))next
{
	UIAlertController *alert = self.progressAlert;
	self.progressAlert = nil;
	UIViewController *presenter = alert.presentingViewController;
	if (alert && presenter && !alert.isBeingDismissed) [presenter dismissViewControllerAnimated:YES completion:next];
	else if (next) next();
}

// Arama açıkken ekranı arama denetleyicisi sunuyor; yeni pencereler en üstteki denetleyiciden açılmalı.
- (UIViewController *)topPresenter
{
	// Başka bir ekran (ör. Satın Alınanlar) üstteyse pencereler onun üzerinden açılır.
	// Sekmeli düzende bu ekran görünmüyor olabilir (ör. Güncellemeler sekmesinden indirme): en üstteki denetleyiciden aç.
	UIViewController *vc = self.view.window.rootViewController ?: self.tabBarController ?: self;
	if (!self.view.window && !self.tabBarController && self.navigationController.topViewController) vc = self.navigationController.topViewController;
	while (vc.presentedViewController && !vc.presentedViewController.isBeingDismissed)
		vc = vc.presentedViewController;
	return vc;
}

@end
