#import "BSVersionHistoryViewController.h"
#import "BSRootViewController.h"
#import "BSAppStoreHistory.h"
#import "BSStore.h"
#import "BSiTunesVersions.h"
#import "BSLocalization.h"

typedef NS_ENUM(NSInteger, BSHistoryFilter) { BSHistoryFilterAll = 0, BSHistoryFilterServer };

@interface BSVersionHistoryViewController ()
@property (nonatomic, copy) NSDictionary *app;
@property (nonatomic, weak) BSRootViewController *host;
@property (nonatomic, copy) NSArray<NSDictionary *> *storeHistory;   // App Store
@property (nonatomic, copy) NSArray<NSDictionary *> *serverVersions; // sunucu: external_identifier, ...
@property (nonatomic, copy) NSString *storeProblem;
@property (nonatomic, copy) NSString *serverProblem;
@property (nonatomic, assign) NSInteger pending;
@property (nonatomic, copy) NSArray<NSDictionary *> *entries;        // birleşik
@property (nonatomic, copy) NSArray<NSDictionary *> *visible;
@property (nonatomic, assign) NSUInteger unknownServerCount;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *resolving;     // sorgusu sürenler
@property (nonatomic, strong) NSMutableSet<NSNumber *> *failed;        // bulunamayanlar
@property (nonatomic, assign) BOOL mergeScheduled;
@property (nonatomic, assign) NSUInteger serverOnlyCount;
@property (nonatomic, strong) NSMutableSet<NSString *> *expanded;
@property (nonatomic, strong) UISegmentedControl *filterControl;
@end

@implementation BSVersionHistoryViewController

- (instancetype)initWithApp:(NSDictionary *)app host:(BSRootViewController *)host
{
	if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {
		_app = [app copy];
		_host = host;
		_expanded = [NSMutableSet set];
	}
	return self;
}

- (long long)appId { return [self.app[@"appId"] longLongValue]; }

- (void)viewDidLoad
{
	[super viewDidLoad];
	self.title = BSL(@"Version History");
	self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
	[self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"Cell"];

	self.filterControl = [[UISegmentedControl alloc] initWithItems:@[BSL(@"All"), BSL(@"Downloadable")]];
	self.filterControl.selectedSegmentIndex = 0;
	[self.filterControl addTarget:self action:@selector(applyFilter) forControlEvents:UIControlEventValueChanged];
	UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 52)];
	self.filterControl.translatesAutoresizingMaskIntoConstraints = NO;
	[header addSubview:self.filterControl];
	header.preservesSuperviewLayoutMargins = YES;
	[NSLayoutConstraint activateConstraints:@[
		[self.filterControl.leadingAnchor constraintEqualToAnchor:header.layoutMarginsGuide.leadingAnchor],
		[self.filterControl.trailingAnchor constraintEqualToAnchor:header.layoutMarginsGuide.trailingAnchor],
		[self.filterControl.centerYAnchor constraintEqualToAnchor:header.centerYAnchor],
	]];
	self.tableView.tableHeaderView = header;

	self.refreshControl = [UIRefreshControl new];
	[self.refreshControl addTarget:self action:@selector(load) forControlEvents:UIControlEventValueChanged];
	self.resolving = [NSMutableSet set];
	self.failed = [NSMutableSet set];
	[self load];
}

- (void)viewDidDisappear:(BOOL)animated
{
	[super viewDidDisappear:animated];
	if (self.isMovingFromParentViewController || self.navigationController == nil) {
		[BSiTunesVersions cancelPendingVersionInfo];
		[self.resolving removeAllObjects];
	}
}

#pragma mark - Yükleme ve birleştirme

- (void)load
{
	if (self.appId <= 0) { self.storeProblem = BSL(@"The app wasn't found on the App Store of the chosen country."); [self merge]; return; }
	self.pending = 2;
	[self.failed removeAllObjects];
	__weak typeof(self) weakSelf = self;
	[BSAppStoreHistory fetchHistoryForAppId:self.appId completion:^(NSArray<NSDictionary *> *entries, NSString *errorMessage) {
		weakSelf.storeHistory = entries ?: @[];
		weakSelf.storeProblem = errorMessage;
		[weakSelf partDone];
	}];
	[BSStore fetchVersionsForAppId:self.appId bundleId:self.app[@"bundleId"] completion:^(NSArray<NSDictionary *> *versions, NSString *sourceNote, NSString *errorMessage) {
		weakSelf.serverVersions = versions ?: @[];
		weakSelf.serverProblem = errorMessage;
		[weakSelf partDone];
	}];
	[self merge];
}

- (void)partDone
{
	self.pending = MAX(0, self.pending - 1);
	if (!self.pending) [self.refreshControl endRefreshing];
	[self merge];
}

- (void)merge
{
	// Sunucudaki sürümlerin bilinen numaraları (sürüm listesi kaydırıldıkça ya da otomatik olarak öğrenilir)
	NSMutableArray *server = [NSMutableArray array];
	NSUInteger unknown = 0;
	NSMutableArray<NSNumber *> *unknownIds = [NSMutableArray array];
	for (NSDictionary *v in self.serverVersions) {
		long long vid = [[NSString stringWithFormat:@"%@", v[@"external_identifier"]] longLongValue];
		NSDictionary *info = vid > 0 ? [BSiTunesVersions cachedInfoForAppId:self.appId versionId:vid] : nil;
		NSString *version = info[@"version"] ?: ([v[@"bundle_version"] isKindOfClass:[NSString class]] && ![v[@"bundle_version"] isEqual:@"?"] ? v[@"bundle_version"] : nil);
		if (!version.length) { unknown++; if (vid > 0) [unknownIds addObject:@(vid)]; continue; }
		NSDate *date = [info[@"released"] isKindOfClass:[NSDate class]] ? info[@"released"] : ([info[@"uploaded"] isKindOfClass:[NSDate class]] ? info[@"uploaded"] : nil);
		NSMutableDictionary *s = [@{@"version": version, @"versionId": @(vid)} mutableCopy];
		if (date) s[@"serverDate"] = date;
		[server addObject:s];
	}
	self.unknownServerCount = unknown;

	NSMutableArray *entries = [NSMutableArray array];
	NSMutableSet *usedServer = [NSMutableSet set];
	for (NSDictionary *e in self.storeHistory) {
		NSMutableDictionary *entry = [@{@"version": e[@"version"]} mutableCopy];
		if (e[@"date"]) entry[@"storeDate"] = e[@"date"];
		if ([e[@"notes"] length]) entry[@"notes"] = e[@"notes"];
		for (NSDictionary *s in server) {
			if ([usedServer containsObject:s[@"versionId"]] || ![BSAppStoreHistory version:s[@"version"] matches:e[@"version"]]) continue;
			entry[@"versionId"] = s[@"versionId"];
			if (s[@"serverDate"]) entry[@"serverDate"] = s[@"serverDate"];
			[usedServer addObject:s[@"versionId"]];
			break;
		}
		[entries addObject:entry];
	}
	// Sadece App Store'un sürüm geçmişi (notlu sürümler) gösterilir; sunucudaki diğer sürümler araya girmez,
	// onlar "Tüm sürümler"de. Sunucu yalnızca bu sürümlerin indirilebilir olup olmadığını bulmak için kullanılır.
	self.serverOnlyCount = server.count - usedServer.count;
	[entries sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
		NSDate *da = a[@"storeDate"] ?: a[@"serverDate"], *db = b[@"storeDate"] ?: b[@"serverDate"];
		if (da && db) return [db compare:da];
		if (da) return NSOrderedAscending;
		if (db) return NSOrderedDescending;
		return [BSAppStoreHistory version:a[@"version"] matches:b[@"version"]] ? NSOrderedSame : [b[@"version"] compare:a[@"version"] options:NSNumericSearch];
	}];
	self.entries = entries;
	[self applyFilter];
	[self resolveUnknown:unknownIds];
}

// Numarası bilinmeyen sunucu sürümleri ekran açıkken kendiliğinden sorulur ("Tüm sürümler"deki
// sorgunun aynısı; sonuç cihazda saklanır). Gelen her sürüm listeye eklenir.
- (void)resolveUnknown:(NSArray<NSNumber *> *)ids
{
	if (self.pending) return;   // önce iki kaynak da gelsin
	__weak typeof(self) weakSelf = self;
	for (NSNumber *vid in ids) {
		if ([self.resolving containsObject:vid] || [self.failed containsObject:vid]) continue;
		[self.resolving addObject:vid];
		[BSiTunesVersions resolveVersionInfo:vid.longLongValue appId:self.appId completion:^(NSDictionary *info, NSString *problem) {
			typeof(self) strongSelf = weakSelf;
			if (!strongSelf || ![strongSelf.resolving containsObject:vid]) return;
			[strongSelf.resolving removeObject:vid];
			if (!info && problem) [strongSelf.failed addObject:vid];   // ikisi de nil: iptal
			[strongSelf scheduleMerge];
		}];
	}
}

// Sonuçlar art arda gelir; liste en fazla yarım saniyede bir yenilenir.
- (void)scheduleMerge
{
	if (self.mergeScheduled) return;
	self.mergeScheduled = YES;
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		self.mergeScheduled = NO;
		[self merge];
	});
}

- (void)applyFilter
{
	NSInteger filter = self.filterControl.selectedSegmentIndex;
	NSMutableArray *list = [NSMutableArray array];
	for (NSDictionary *e in self.entries) {
		if (filter == BSHistoryFilterServer && !e[@"versionId"]) continue;
		[list addObject:e];
	}
	self.visible = list;
	[self.tableView reloadData];
}

#pragma mark - Tablo

- (NSString *)dateText:(NSDate *)date
{
	if (!date) return nil;
	return BSDateText(date);
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
	return MAX(self.visible.count, (NSUInteger)1);
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
	if (!self.visible.count) return nil;
	return BSLF(@"%lu versions", (unsigned long)self.visible.count);
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
	NSMutableArray *notes = [NSMutableArray array];
	[notes addObject:BSL(@"The version history and notes Apple shows on the app's App Store page. Server: the date of the same version's package on Apple's server, if Apple still serves it for download.")];
	if (self.serverOnlyCount) [notes addObject:BSLF(@"%lu more versions on the server aren't in the App Store's history. They are listed in \"All versions\".", (unsigned long)self.serverOnlyCount)];
	if (self.resolving.count) [notes addObject:BSLF(@"Matching %lu versions on the server with the App Store history… The download buttons appear as they arrive.", (unsigned long)self.resolving.count)];
	if (self.failed.count) [notes addObject:BSLF(@"The numbers of %lu versions on the server couldn't be found. Pull down to try again.", (unsigned long)self.failed.count)];
	if (self.storeProblem) [notes addObject:[BSL(@"App Store: ") stringByAppendingString:self.storeProblem]];
	if (self.serverProblem) [notes addObject:[BSL(@"Server: ") stringByAppendingString:self.serverProblem]];
	return [notes componentsJoinedByString:@"\n\n"];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
	UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Cell" forIndexPath:indexPath];
	UIListContentConfiguration *content = [UIListContentConfiguration subtitleCellConfiguration];
	cell.accessoryView = nil;
	if (!self.visible.count) {
		content.text = self.pending ? BSL(@"Loading the version history…") : BSL(@"No versions to show.");
		content.textProperties.color = [UIColor secondaryLabelColor];
		cell.selectionStyle = UITableViewCellSelectionStyleNone;
		cell.contentConfiguration = content;
		return cell;
	}
	NSDictionary *e = self.visible[indexPath.row];
	content.text = BSLF(@"Version %@", e[@"version"]);
	content.textProperties.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];

	NSMutableArray *dates = [NSMutableArray array];
	if (e[@"storeDate"]) [dates addObject:BSLF(@"App Store: %@", [self dateText:e[@"storeDate"]])];
	if (e[@"serverDate"]) [dates addObject:BSLF(@"Server: %@", [self dateText:e[@"serverDate"]])];
	if (e[@"versionId"]) [dates addObject:[NSString stringWithFormat:@"ID %@", e[@"versionId"]]];
	else [dates addObject:BSL(@"not on the server")];
	UIFont *small = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
	NSMutableAttributedString *text = [[NSMutableAttributedString alloc] initWithString:[dates componentsJoinedByString:@" · "]
	                                                                         attributes:@{NSFontAttributeName: small, NSForegroundColorAttributeName: [UIColor secondaryLabelColor]}];
	NSString *notes = e[@"notes"];
	BOOL expanded = [self.expanded containsObject:e[@"version"]];
	if (notes.length) {
		NSString *shown = notes;
		if (!expanded) {
			NSArray *lines = [notes componentsSeparatedByString:@"\n"];
			if (lines.count > 4 || notes.length > 240) {
				shown = [[lines subarrayWithRange:NSMakeRange(0, MIN(lines.count, (NSUInteger)4))] componentsJoinedByString:@"\n"];
				if (shown.length > 240) shown = [shown substringToIndex:240];
				shown = [shown stringByAppendingFormat:@"… %@", BSL(@"more")];
			}
		}
		[text appendAttributedString:[[NSAttributedString alloc] initWithString:[@"\n\n" stringByAppendingString:shown]
		                                                             attributes:@{NSFontAttributeName: [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline], NSForegroundColorAttributeName: [UIColor labelColor]}]];
	}
	content.secondaryAttributedText = text;
	content.textToSecondaryTextVerticalPadding = 4;
	cell.selectionStyle = notes.length ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;

	if (e[@"versionId"] && self.host) {
		UIButtonConfiguration *config = [UIButtonConfiguration grayButtonConfiguration];
		config.title = BSL(@"GET");
		config.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
		config.contentInsets = NSDirectionalEdgeInsetsMake(5, 12, 5, 12);
		config.titleTextAttributesTransformer = ^NSDictionary *(NSDictionary *attributes) {
			NSMutableDictionary *a = [attributes mutableCopy];
			a[NSFontAttributeName] = [UIFont systemFontOfSize:14 weight:UIFontWeightBold];
			return a;
		};
		__weak typeof(self) weakSelf = self;
		UIButton *button = [UIButton buttonWithConfiguration:config primaryAction:[UIAction actionWithHandler:^(UIAction *a) {
			[weakSelf.host chooseActionForApp:weakSelf.app versionId:[e[@"versionId"] longLongValue] version:e[@"version"]];
		}]];
		[button sizeToFit];
		cell.accessoryView = button;
	}
	cell.contentConfiguration = content;
	return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
	[tableView deselectRowAtIndexPath:indexPath animated:YES];
	if (!self.visible.count) return;
	NSString *version = self.visible[indexPath.row][@"version"];
	if ([self.expanded containsObject:version]) [self.expanded removeObject:version];
	else [self.expanded addObject:version];
	[tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationAutomatic];
}

- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath point:(CGPoint)point
{
	if (!self.visible.count) return nil;
	NSDictionary *e = self.visible[indexPath.row];
	return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggested) {
		NSMutableArray *actions = [NSMutableArray array];
		if ([e[@"notes"] length]) {
			[actions addObject:[UIAction actionWithTitle:BSL(@"Copy notes") image:[UIImage systemImageNamed:@"doc.on.doc"] identifier:nil handler:^(UIAction *a) {
				[UIPasteboard generalPasteboard].string = e[@"notes"];
			}]];
		}
		if (e[@"versionId"]) {
			[actions addObject:[UIAction actionWithTitle:BSL(@"Copy version ID") image:[UIImage systemImageNamed:@"number"] identifier:nil handler:^(UIAction *a) {
				[UIPasteboard generalPasteboard].string = [NSString stringWithFormat:@"%@", e[@"versionId"]];
			}]];
		}
		return [UIMenu menuWithTitle:@"" children:actions];
	}];
}

@end
