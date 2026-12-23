#import "BSLibraryViewController.h"
#import "BSIPADetailViewController.h"
#import "BSIPALibrary.h"
#import "BSBackup.h"
#import "BSLocalization.h"
#import "UIViewController+BSAlerts.h"

@interface UIImage (BSLibraryPrivate)
+ (UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)bundleIdentifier format:(int)format scale:(CGFloat)scale;
@end

typedef NS_ENUM(NSInteger, BSLibrarySort) {
	BSLibrarySortDate = 0,
	BSLibrarySortName,
	BSLibrarySortSize,
};

static NSString *const kBSLibrarySortKey = @"BSLibrarySort";

UIImage *BSIconForIPA(BSIPAInfo *info)
{
	static NSCache *cache;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ cache = [NSCache new]; });
	NSString *key = info.iconPath ?: info.bundleId ?: info.path;
	UIImage *icon = key ? [cache objectForKey:key] : nil;
	if (icon) return icon;
	if (info.iconPath) icon = [UIImage imageWithContentsOfFile:info.iconPath];
	if (!icon && info.bundleId && [BSBackup isInstalled:info.bundleId] &&
	    [UIImage respondsToSelector:@selector(_applicationIconImageForBundleIdentifier:format:scale:)]) {
		icon = [UIImage _applicationIconImageForBundleIdentifier:info.bundleId format:0 scale:[UIScreen mainScreen].scale];
	}
	if (!icon) icon = [UIImage systemImageNamed:@"app.dashed"];
	if (key) [cache setObject:icon forKey:key];
	return icon;
}

@interface BSLibraryViewController () <UISearchResultsUpdating>
@property (nonatomic, copy) NSArray<BSIPAInfo *> *items;
@property (nonatomic, copy) NSArray<BSIPAInfo *> *filtered;
@property (nonatomic, strong) UISearchController *searchController;
@property (nonatomic, strong) NSDateFormatter *dateFormatter;
@property (nonatomic) BOOL loading;
@end

@implementation BSLibraryViewController

- (instancetype)init
{
	return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad
{
	[super viewDidLoad];
	self.title = BSL(@"Library");
	self.dateFormatter = [NSDateFormatter new];
	self.dateFormatter.dateStyle = NSDateFormatterMediumStyle;
	self.dateFormatter.timeStyle = NSDateFormatterShortStyle;
	[self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"Cell"];

	self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
	self.searchController.searchResultsUpdater = self;
	self.searchController.obscuresBackgroundDuringPresentation = NO;
	self.searchController.searchBar.placeholder = BSL(@"Search IPAs");
	self.navigationItem.searchController = self.searchController;
	self.definesPresentationContext = YES;

	self.refreshControl = [UIRefreshControl new];
	[self.refreshControl addTarget:self action:@selector(reload) forControlEvents:UIControlEventValueChanged];
	[self updateSortMenu];
}

- (void)viewWillAppear:(BOOL)animated
{
	[super viewWillAppear:animated];
	[self reload];
}

#pragma mark - Sıralama

- (BSLibrarySort)sortMode
{
	return (BSLibrarySort)[[NSUserDefaults standardUserDefaults] integerForKey:kBSLibrarySortKey];
}

- (void)updateSortMenu
{
	BSLibrarySort current = [self sortMode];
	NSArray *modes = @[@[@(BSLibrarySortDate), BSL(@"Date"), @"calendar"],
	                   @[@(BSLibrarySortName), BSL(@"Name"), @"textformat"],
	                   @[@(BSLibrarySortSize), BSL(@"Size"), @"externaldrive"]];
	NSMutableArray *actions = [NSMutableArray array];
	for (NSArray *m in modes) {
		BSLibrarySort mode = [m[0] integerValue];
		UIAction *a = [UIAction actionWithTitle:m[1] image:[UIImage systemImageNamed:m[2]] identifier:nil handler:^(UIAction *action) {
			[[NSUserDefaults standardUserDefaults] setInteger:mode forKey:kBSLibrarySortKey];
			[self updateSortMenu];
			[self applyFilter];
		}];
		a.state = mode == current ? UIMenuElementStateOn : UIMenuElementStateOff;
		[actions addObject:a];
	}
	UIMenu *menu = [UIMenu menuWithTitle:BSL(@"Sort by") children:actions];
	self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"arrow.up.arrow.down.circle"] menu:menu];
}

#pragma mark - Veri

- (void)reload
{
	if (self.loading) return;
	self.loading = YES;
	if (self.items == nil) [self.tableView reloadData];  // "Yükleniyor" yazısı için
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		NSArray *all = [BSIPALibrary allIPAs];
		dispatch_async(dispatch_get_main_queue(), ^{
			self.loading = NO;
			self.items = all;
			[self.refreshControl endRefreshing];
			[self applyFilter];
		});
	});
}

- (void)applyFilter
{
	NSArray<BSIPAInfo *> *list = self.items ?: @[];
	NSString *query = self.searchController.searchBar.text;
	if (query.length) {
		NSPredicate *p = [NSPredicate predicateWithFormat:@"name CONTAINS[cd] %@ OR bundleId CONTAINS[cd] %@ OR fileName CONTAINS[cd] %@ OR version CONTAINS[cd] %@", query, query, query, query];
		list = [list filteredArrayUsingPredicate:p];
	}
	switch ([self sortMode]) {
		case BSLibrarySortName:
			list = [list sortedArrayUsingComparator:^NSComparisonResult(BSIPAInfo *a, BSIPAInfo *b) {
				return [(a.name ?: a.fileName) localizedCaseInsensitiveCompare:(b.name ?: b.fileName)];
			}];
			break;
		case BSLibrarySortSize:
			list = [list sortedArrayUsingComparator:^NSComparisonResult(BSIPAInfo *a, BSIPAInfo *b) {
				return a.fileSize == b.fileSize ? NSOrderedSame : (a.fileSize > b.fileSize ? NSOrderedAscending : NSOrderedDescending);
			}];
			break;
		default:
			list = [list sortedArrayUsingComparator:^NSComparisonResult(BSIPAInfo *a, BSIPAInfo *b) {
				return [(b.fileDate ?: [NSDate distantPast]) compare:(a.fileDate ?: [NSDate distantPast])];
			}];
			break;
	}
	self.filtered = list;
	[self.tableView reloadData];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController
{
	[self applyFilter];
}

#pragma mark - Tablo

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
	return self.filtered.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
	if (self.items == nil) return BSL(@"Loading…");
	unsigned long long total = 0;
	for (BSIPAInfo *i in self.items) total += i.fileSize;
	NSString *size = [NSByteCountFormatter stringFromByteCount:(long long)total countStyle:NSByteCountFormatterCountStyleFile];
	return BSLF(@"%lu IPAs · %@", (unsigned long)self.items.count, size);
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
	if (self.items == nil) return nil;
	if (self.items.count == 0) return BSL(@"No IPAs yet. Tap an app on the home screen and choose \"Export as IPA\".");
	return BSLF(@"IPAs are stored here:\n%@", [BSIPALibrary directory]);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
	UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Cell" forIndexPath:indexPath];
	BSIPAInfo *info = self.filtered[indexPath.row];

	UIListContentConfiguration *content = [UIListContentConfiguration subtitleCellConfiguration];
	content.text = info.name ?: info.fileName;
	NSMutableArray *parts = [NSMutableArray array];
	if (info.encryption == BSEncryptionFairPlay) [parts addObject:@"🔒"];
	else if (info.encryption == BSEncryptionNone) [parts addObject:@"🔓"];
	if (info.version) [parts addObject:[@"v" stringByAppendingString:info.version]];
	if ([info contains32Bit]) [parts addObject:@"32-bit"];
	[parts addObject:[NSByteCountFormatter stringFromByteCount:(long long)info.fileSize countStyle:NSByteCountFormatterCountStyleFile]];
	if (info.fileDate) [parts addObject:BSLocalDateText(info.fileDate, NO)];
	if (!info.readable) [parts addObject:BSL(@"Unreadable")];
	content.secondaryText = [parts componentsJoinedByString:@" · "];
	content.secondaryTextProperties.color = [UIColor secondaryLabelColor];
	content.image = BSIconForIPA(info);
	content.imageProperties.maximumSize = CGSizeMake(40, 40);
	content.imageProperties.reservedLayoutSize = CGSizeMake(40, 40);
	content.imageProperties.cornerRadius = 9;
	cell.contentConfiguration = content;
	cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
	return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
	[tableView deselectRowAtIndexPath:indexPath animated:YES];
	BSIPADetailViewController *vc = [[BSIPADetailViewController alloc] initWithInfo:self.filtered[indexPath.row]];
	[self.navigationController pushViewController:vc animated:YES];
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle forRowAtIndexPath:(NSIndexPath *)indexPath
{
	if (editingStyle != UITableViewCellEditingStyleDelete) return;
	BSIPAInfo *info = self.filtered[indexPath.row];
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:BSL(@"Delete IPA?") message:info.fileName preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
	[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Delete") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
		NSString *error = nil;
		if (![BSIPALibrary deleteIPA:info error:&error]) [self bs_showAlert:BSL(@"Couldn't delete") message:error];
		[self reload];
	}]];
	[self presentViewController:alert animated:YES completion:nil];
}

@end
