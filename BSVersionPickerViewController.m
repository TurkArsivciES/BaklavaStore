#import "BSCompat.h"
#import "BSVersionPickerViewController.h"
#import "BSLocalization.h"
#import "BSFavorites.h"
#import "BSiTunesVersions.h"
#import "BSDownloadLink.h"
#import "BSMachO.h"
#import "BSActivityBanner.h"
#import "BSVersionDetailViewController.h"

typedef NS_ENUM(NSInteger, BSPickerSection) {
	BSPickerSectionFavorites = 0,
	BSPickerSectionAll,
	BSPickerSectionCount
};

static NSString *BSText(id value)
{
	return value ? [NSString stringWithFormat:@"%@", value] : nil;
}

typedef NS_ENUM(NSInteger, BSCompatFilter) { BSCompatFilterAll = 0, BSCompatFilterWorks, BSCompatFilterDoesNotWork };
typedef NS_ENUM(NSInteger, BSArchFilter) { BSArchFilterAll = 0, BSArchFilter32, BSArchFilter64 };

// 9 Eylül 2013 (ilk 64-bit iPhone) öncesi yüklenen ve mimarisi okunamayan sürümler 32-bit sayılır (BSCompat ile aynı).
static const NSTimeInterval kBSFirst64BitDate = 1378684800;

@interface BSVersionPickerViewController () <UISearchResultsUpdating>
// Filtreler
@property (nonatomic, assign) BSCompatFilter compatFilter;
@property (nonatomic, assign) BSArchFilter archFilter;
@property (nonatomic, assign) NSInteger yearFilter;          // 0 = tüm yıllar
@property (nonatomic, assign) BOOL favoritesOnly;
@property (nonatomic, assign) BOOL oldestFirst;
@property (nonatomic, assign) NSUInteger waitingCount;       // filtre için bilgisi henüz gelmemiş sürüm sayısı
@property (nonatomic, assign) NSUInteger unknownCount;       // bilgisi bulunamadığı için filtrede gösterilmeyen
@property (nonatomic, assign) BOOL refilterScheduled;
@property (nonatomic, copy) NSArray<NSDictionary *> *versions;
@property (nonatomic, copy) NSArray<NSDictionary *> *filtered;
@property (nonatomic, copy) NSArray<NSDictionary *> *favorites;   // bundle_version / external_identifier biçiminde
@property (nonatomic, copy) NSDictionary *appInfo;
@property (nonatomic, assign) long long appId;
@property (nonatomic, copy) BSVersionPickerCompletion completion;
@property (nonatomic, strong) UISearchController *searchController;
// iTunes'tan sonradan öğrenilen sürüm bilgileri: versionId -> {version, build, uploaded, size} (boş = bulunamadı)
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSDictionary *> *resolvedInfo;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *pendingNames;
// Bilgisi bulunamayan sürümlerin nedeni: versionId -> kısa açıklama
@property (nonatomic, strong) NSMutableDictionary<NSNumber *, NSString *> *problems;
@end

@implementation BSVersionPickerViewController

- (instancetype)initWithVersions:(NSArray<NSDictionary *> *)versions appInfo:(NSDictionary *)appInfo completion:(BSVersionPickerCompletion)completion
{
	self = [super initWithStyle:UITableViewStyleInsetGrouped];
	if (self) {
		// En yeni sürüm üstte görünsün.
		_versions = [[versions ?: @[] reverseObjectEnumerator] allObjects];
		_filtered = _versions;
		_appInfo = [appInfo copy] ?: @{};
		_appId = [_appInfo[@"appId"] respondsToSelector:@selector(longLongValue)] ? [_appInfo[@"appId"] longLongValue] : 0;
		_completion = [completion copy];
	}
	return self;
}

- (void)viewDidLoad
{
	[super viewDidLoad];
	self.title = BSL(@"Choose Version");
	[self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"VersionCell"];
	self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(cancelTapped)];

	self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
	self.searchController.searchResultsUpdater = self;
	self.searchController.obscuresBackgroundDuringPresentation = NO;
	self.searchController.searchBar.placeholder = BSL(@"Search versions (e.g. 2.4)");
	self.navigationItem.searchController = self.searchController;
	self.navigationItem.hidesSearchBarWhenScrolling = NO;
	self.definesPresentationContext = YES;

	[self reloadFavorites];
	[self updateFilterButton];
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(favoritesChanged) name:BSFavoritesDidChangeNotification object:nil];

	// Aşağı çekince bulunamayan sürümler tekrar sorulur.
	if (self.appId > 0) {
		UIRefreshControl *refresh = [UIRefreshControl new];
		[refresh addTarget:self action:@selector(retryUnknownVersions) forControlEvents:UIControlEventValueChanged];
		self.refreshControl = refresh;
	}
}

// Bilgisi bulunamayan sürümleri unut ve görünen satırları yeniden sor.
- (void)retryUnknownVersions
{
	[BSiTunesVersions forgetFailuresForAppId:self.appId];
	for (NSNumber *vid in self.problems.allKeys) [self.resolvedInfo removeObjectForKey:vid];
	[self.problems removeAllObjects];
	[self.refreshControl endRefreshing];
	[self applyFilters];
}

- (void)retryVersion:(NSDictionary *)v
{
	NSNumber *vid = @([self versionIdOf:v]);
	[BSiTunesVersions forgetFailuresForAppId:self.appId];
	[self.resolvedInfo removeObjectForKey:vid];
	[self.problems removeObjectForKey:vid];
	[self.tableView reloadData];
}

- (void)dealloc
{
	[[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewDidDisappear:(BOOL)animated
{
	[super viewDidDisappear:animated];
	// Ekran kapandıysa sırada bekleyen numara isteklerine gerek yok.
	if (self.isBeingDismissed || self.navigationController.isBeingDismissed) [BSiTunesVersions cancelPendingVersionInfo];
}

#pragma mark - Sürüm bilgileri

// Sürümün bilinen bilgileri: listedeki değerler + sonradan öğrenilenler + önbellek
- (NSDictionary *)infoOf:(NSDictionary *)v
{
	NSMutableDictionary *info = [NSMutableDictionary dictionary];
	long long vid = [self versionIdOf:v];
	NSDictionary *cached = self.appId > 0 ? [BSiTunesVersions cachedInfoForAppId:self.appId versionId:vid] : nil;
	if (cached) [info addEntriesFromDictionary:cached];
	NSDictionary *resolved = self.resolvedInfo[@(vid)];
	if (resolved.count) [info addEntriesFromDictionary:resolved];
	if (v[@"bundle_version"] && ![v[@"bundle_version"] isEqual:@"?"]) info[@"version"] = [NSString stringWithFormat:@"%@", v[@"bundle_version"]];
	for (NSString *key in @[@"build", @"released", @"uploaded", @"size", @"dateSource"]) if (v[key]) info[key] = v[key];
	return info;
}

// Sürümün gösterilecek numarası (bilinmiyorsa nil)
- (NSString *)nameOf:(NSDictionary *)v
{
	return [self infoOf:v][@"version"];
}

// Bilgisi eksik sürümü iTunes'a sor; gelince satırı yenile.
- (void)resolveInfoIfNeeded:(NSDictionary *)v
{
	if (self.appId <= 0) return;
	NSDictionary *info = [self infoOf:v];
	if (info[@"version"] && [BSiTunesVersions isInfoComplete:info]) return;
	NSNumber *vid = @([self versionIdOf:v]);
	if (vid.longLongValue <= 0 || self.resolvedInfo[vid] || [self.pendingNames containsObject:vid]) return;
	if (!self.resolvedInfo) {
		self.resolvedInfo = [NSMutableDictionary dictionary];
		self.pendingNames = [NSMutableSet set];
		self.problems = [NSMutableDictionary dictionary];
	}
	[self.pendingNames addObject:vid];
	__weak typeof(self) weakSelf = self;
	[BSiTunesVersions resolveVersionInfo:vid.longLongValue appId:self.appId completion:^(NSDictionary *result, NSString *problem) {
		// Sonuç hemen (önbellekten) gelse bile tablo güncellemesi bir sonraki turda yapılsın.
		dispatch_async(dispatch_get_main_queue(), ^{
			BSVersionPickerViewController *me = weakSelf;
			if (!me) return;
			[me.pendingNames removeObject:vid];
			// İptal edildiyse (ikisi de nil) satır bir sonraki gösterimde tekrar sorulsun.
			if (!result && !problem) return;
			me.resolvedInfo[vid] = result ?: @{};
			if (problem && !result) me.problems[vid] = problem;
			else [me.problems removeObjectForKey:vid];
			NSMutableArray *paths = [NSMutableArray array];
			for (NSIndexPath *path in me.tableView.indexPathsForVisibleRows) {
				NSArray *items = [me itemsInSection:path.section];
				if (path.row < (NSInteger)items.count && [me versionIdOf:items[path.row]] == vid.longLongValue) [paths addObject:path];
			}
			// Filtre açıksa liste yeniden süzülür (yeni bilgiyle sürüm filtreye girebilir ya da çıkabilir).
			if ([me needsVersionInfo]) { [me scheduleRefilter]; return; }
			if (paths.count) [me.tableView reloadRowsAtIndexPaths:paths withRowAnimation:UITableViewRowAnimationNone];
		});
	}];
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath
{
	NSArray *items = [self itemsInSection:indexPath.section];
	if (indexPath.row < (NSInteger)items.count) [self resolveInfoIfNeeded:items[indexPath.row]];
}

- (void)cancelTapped
{
	[self dismissViewControllerAnimated:YES completion:nil];
}

#pragma mark - Kod imzası

// Sürümün kod imzasını Apple'ın sunucusundaki paketten okur; ilerleme üstteki kartta görünür.
- (void)checkSignatureOf:(NSDictionary *)v
{
	[self checkSignatureOf:v completion:nil];
}

- (void)checkSignatureOf:(NSDictionary *)v completion:(void (^)(void))done
{
	long long vid = [self versionIdOf:v];
	if (self.appId <= 0 || vid <= 0) return;
	if ([BSiTunesVersions isCheckingSignature]) {
		UIAlertController *alert = [UIAlertController alertControllerWithTitle:BSL(@"Another signature check is in progress.") message:nil preferredStyle:UIAlertControllerStyleAlert];
		[alert addAction:[UIAlertAction actionWithTitle:BSL(@"OK") style:UIAlertActionStyleCancel handler:nil]];
		[self presentViewController:alert animated:YES completion:nil];
		return;
	}
	NSString *bannerId = @"signature-check";
	NSString *name = [self nameOf:v] ?: [NSString stringWithFormat:@"ID %lld", vid];
	NSString *app = [self.appInfo[@"name"] isKindOfClass:[NSString class]] ? self.appInfo[@"name"] : nil;
	NSString *title = BSLF(@"Code signature: %@", app ? [NSString stringWithFormat:@"%@ %@", app, name] : name);
	[BSActivityBanner showItem:bannerId title:title detail:BSL(@"Asking iTunes for the package…") fraction:-1 icon:nil cancel:^{
		[BSiTunesVersions cancelSignatureCheck];
	} tap:nil];
	__weak typeof(self) weakSelf = self;
	[BSiTunesVersions checkSignatureForAppId:self.appId versionId:vid progress:^(long long done, long long total) {
		NSString *doneText = [NSByteCountFormatter stringFromByteCount:done countStyle:NSByteCountFormatterCountStyleFile];
		NSString *totalText = [NSByteCountFormatter stringFromByteCount:total countStyle:NSByteCountFormatterCountStyleFile];
		double fraction = total > 0 ? (double)done / total : -1;
		[BSActivityBanner updateItem:bannerId detail:[NSString stringWithFormat:@"%d%% · %@ / %@", (int)(fraction * 100), doneText, totalText] fraction:fraction];
	} completion:^(NSDictionary *fields, NSString *problem) {
		if (!fields && !problem) { [BSActivityBanner removeItem:bannerId]; return; }   // iptal
		if (!fields) {
			[BSActivityBanner finishItem:bannerId success:NO detail:problem removeAfter:8 tap:nil];
			if (done) done();
			return;
		}
		BOOL modern = [fields[@"sigModern"] boolValue];
		NSString *detail = modern ? BSLF(@"iOS 15+ can install it · CodeDirectory v=%x", [fields[@"sigCDVersion"] unsignedIntValue])
		                          : BSLF(@"Old signature: iOS 15+ can't install it · CodeDirectory v=%x%@", [fields[@"sigCDVersion"] unsignedIntValue],
		                                 [fields[@"sigDER"] boolValue] ? @"" : BSL(@", no DER entitlements"));
		[BSActivityBanner finishItem:bannerId success:modern detail:detail removeAfter:8 tap:nil];
		BSVersionPickerViewController *me = weakSelf;
		if (!me) return;
		// Sonuç sürüm bilgisine kaydedildi; satır (ve açıksa filtre) güncellensin.
		if ([me needsVersionInfo]) [me applyFilters];
		else [me.tableView reloadData];
		if (done) done();
	}];
}

#pragma mark - Favoriler

- (void)reloadFavorites
{
	NSMutableArray *list = [NSMutableArray array];
	if (self.appId > 0) {
		for (NSDictionary *f in [BSFavorites favoriteVersionsForAppId:self.appId]) {
			[list addObject:@{@"bundle_version": BSText(f[@"version"]) ?: @"?",
			                  @"external_identifier": BSText(f[@"versionId"]) ?: @"0"}];
		}
	}
	self.favorites = list;
}

- (void)favoritesChanged
{
	[self reloadFavorites];
	if (self.favoritesOnly) [self applyFilters];
	else [self.tableView reloadData];
}

- (long long)versionIdOf:(NSDictionary *)v
{
	return [BSText(v[@"external_identifier"]) longLongValue];
}

- (BOOL)isFavorite:(NSDictionary *)v
{
	return self.appId > 0 && [BSFavorites isFavoriteVersion:[self versionIdOf:v] appId:self.appId];
}

- (void)toggleFavorite:(NSDictionary *)v
{
	long long versionId = [self versionIdOf:v];
	if (self.appId <= 0 || versionId <= 0) return;
	if ([self isFavorite:v]) {
		[BSFavorites removeFavoriteVersion:versionId appId:self.appId];
	} else {
		NSMutableDictionary *entry = [NSMutableDictionary dictionary];
		entry[@"appId"] = @(self.appId);
		entry[@"versionId"] = @(versionId);
		entry[@"version"] = [self nameOf:v] ?: @"?";
		for (NSString *key in @[@"name", @"bundleId", @"artworkURL"])
			if ([self.appInfo[key] isKindOfClass:[NSString class]]) entry[key] = self.appInfo[key];
		[BSFavorites addFavoriteVersion:entry];
	}
	UIImpactFeedbackGenerator *haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
	[haptic impactOccurred];
}

#pragma mark - Arama

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController
{
	[self applyFilters];
}

- (BOOL)isSearching
{
	return self.searchController.searchBar.text.length > 0;
}

#pragma mark - Filtreler

// Sürüm bilgisine ihtiyaç duyan filtrelerden biri açık mı (uyumluluk, mimari, yıl)
- (BOOL)needsVersionInfo
{
	return self.compatFilter != BSCompatFilterAll || self.archFilter != BSArchFilterAll || self.yearFilter != 0;
}

- (BOOL)isFiltering
{
	return [self isSearching] || [self needsVersionInfo] || self.favoritesOnly;
}

// Sürümün tarihi: IPA'nın Info.plist tarihi, yoksa paketin yüklenme tarihi
- (NSDate *)dateOf:(NSDictionary *)info
{
	if ([info[@"released"] isKindOfClass:[NSDate class]]) return info[@"released"];
	if ([info[@"uploaded"] isKindOfClass:[NSDate class]]) return info[@"uploaded"];
	return nil;
}

- (NSInteger)yearOf:(NSDictionary *)info
{
	NSDate *date = [self dateOf:info];
	if (!date) return 0;
	static NSCalendar *calendar;
	if (!calendar) {
		calendar = [[NSCalendar alloc] initWithCalendarIdentifier:NSCalendarIdentifierGregorian];
		calendar.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];   // Apple tarihleri UTC
	}
	return [calendar component:NSCalendarUnitYear fromDate:date];
}

// Bu sürümün bilgisi tamam mı (ya da sorulup bulunamadı mı): filtre artık karar verebilir.
- (BOOL)isSettled:(NSDictionary *)v
{
	NSDictionary *info = [self infoOf:v];
	if (info[@"version"] && [BSiTunesVersions isInfoComplete:info]) return YES;
	return self.resolvedInfo[@([self versionIdOf:v])] != nil;
}

// 1: evet, 0: hayır, -1: bilinmiyor
- (NSInteger)info:(NSDictionary *)info hasArch:(BSArchFilter)arch
{
	NSUInteger archs = [info[@"archs"] unsignedIntegerValue];
	if (archs & (BSArch32BitMask | BSArchARM64 | BSArchARM64e)) {
		BOOL has = arch == BSArchFilter32 ? (archs & BSArch32BitMask) != 0 : (archs & (BSArchARM64 | BSArchARM64e)) != 0;
		return has ? 1 : 0;
	}
	if ([info[@"requires64"] boolValue]) return arch == BSArchFilter64 ? 1 : 0;
	NSDate *date = [self dateOf:info];
	if (date && date.timeIntervalSince1970 < kBSFirst64BitDate) return arch == BSArchFilter32 ? 1 : 0;
	return -1;
}

// 1: filtreden geçer, 0: geçmez, -1: henüz bilinmiyor
- (NSInteger)passesInfoFilters:(NSDictionary *)v
{
	NSDictionary *info = [self infoOf:v];
	BOOL settled = [self isSettled:v];
	if (self.compatFilter != BSCompatFilterAll) {
		BSCompatLevel level = [BSCompat evaluate:info summary:NULL reasons:NULL];
		if (level == BSCompatUnknown) return settled ? 0 : -1;
		BOOL works = level != BSCompatNo;
		if (works != (self.compatFilter == BSCompatFilterWorks)) return 0;
	}
	if (self.archFilter != BSArchFilterAll) {
		NSInteger has = [self info:info hasArch:self.archFilter];
		if (has < 0) return settled ? 0 : -1;
		if (!has) return 0;
	}
	if (self.yearFilter != 0) {
		NSInteger year = [self yearOf:info];
		if (year == 0) return settled ? 0 : -1;
		if (year != self.yearFilter) return 0;
	}
	return 1;
}

- (void)applyFilters
{
	NSString *query = self.searchController.searchBar.text.lowercaseString;
	NSArray *ordered = self.oldestFirst ? [[self.versions reverseObjectEnumerator] allObjects] : self.versions;
	NSMutableArray *results = [NSMutableArray array];
	NSUInteger waiting = 0, unknown = 0;
	BOOL needsInfo = [self needsVersionInfo];
	for (NSDictionary *v in ordered) {
		if (self.favoritesOnly && ![self isFavorite:v]) continue;
		if (query.length) {
			// Aramada build numarası ve ID de eşleşsin
			NSDictionary *info = [self infoOf:v];
			NSString *haystack = [[NSString stringWithFormat:@"%@ %@ %@", info[@"version"] ?: @"", info[@"build"] ?: @"", v[@"external_identifier"] ?: @""] lowercaseString];
			if (![haystack containsString:query]) continue;
		}
		if (needsInfo) {
			NSInteger pass = [self passesInfoFilters:v];
			if (pass < 0) {
				waiting++;
				[self resolveInfoIfNeeded:v];   // filtrenin karar verebilmesi için bilgisi sorulur
				continue;
			}
			if (pass == 0) {
				if ([self isSettled:v] && ![self nameOf:v]) unknown++;
				continue;
			}
		}
		[results addObject:v];
	}
	self.filtered = results;
	self.waitingCount = waiting;
	self.unknownCount = unknown;
	[self updateFilterButton];
	[self.tableView reloadData];
}

// Sürüm bilgileri geldikçe filtre en fazla saniyede birkaç kez yeniden uygulanır.
- (void)scheduleRefilter
{
	if (self.refilterScheduled) return;
	self.refilterScheduled = YES;
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
		self.refilterScheduled = NO;
		[self applyFilters];
	});
}

- (UIAction *)choice:(NSString *)title icon:(NSString *)icon on:(BOOL)on handler:(void (^)(void))handler
{
	UIAction *action = [UIAction actionWithTitle:title image:icon ? [UIImage systemImageNamed:icon] : nil identifier:nil handler:^(UIAction *a) { handler(); }];
	action.state = on ? UIMenuElementStateOn : UIMenuElementStateOff;
	return action;
}

- (UIMenu *)submenu:(NSString *)title icon:(NSString *)icon children:(NSArray *)children
{
	UIMenu *menu = [UIMenu menuWithTitle:title image:[UIImage systemImageNamed:icon] identifier:nil options:UIMenuOptionsSingleSelection children:children];
	if (@available(iOS 15.0, *)) {
		// Alt menünün yanında seçili değer görünsün.
		for (UIAction *a in children) if ([a isKindOfClass:[UIAction class]] && a.state == UIMenuElementStateOn) { menu.subtitle = a.title; break; }
	}
	return menu;
}

- (void)updateFilterButton
{
	__weak typeof(self) weakSelf = self;
	void (^refresh)(void) = ^{ [weakSelf applyFilters]; };

	UIMenu *compat = [self submenu:BSL(@"Compatibility") icon:@"checkmark.shield" children:@[
		[self choice:BSL(@"All") icon:nil on:self.compatFilter == BSCompatFilterAll handler:^{ weakSelf.compatFilter = BSCompatFilterAll; refresh(); }],
		[self choice:BSL(@"Works on this device") icon:@"checkmark.circle" on:self.compatFilter == BSCompatFilterWorks handler:^{ weakSelf.compatFilter = BSCompatFilterWorks; refresh(); }],
		[self choice:BSL(@"Doesn't work on this device") icon:@"xmark.circle" on:self.compatFilter == BSCompatFilterDoesNotWork handler:^{ weakSelf.compatFilter = BSCompatFilterDoesNotWork; refresh(); }],
	]];
	UIMenu *arch = [self submenu:BSL(@"Architecture") icon:@"cpu" children:@[
		[self choice:BSL(@"All") icon:nil on:self.archFilter == BSArchFilterAll handler:^{ weakSelf.archFilter = BSArchFilterAll; refresh(); }],
		[self choice:BSL(@"32-bit (armv6/armv7)") icon:nil on:self.archFilter == BSArchFilter32 handler:^{ weakSelf.archFilter = BSArchFilter32; refresh(); }],
		[self choice:BSL(@"64-bit (arm64)") icon:nil on:self.archFilter == BSArchFilter64 handler:^{ weakSelf.archFilter = BSArchFilter64; refresh(); }],
	]];

	// Yıllar bilinen tarihlerden çıkar; menü her açılışta yeniden kurulur (bilgiler geldikçe yıllar artar).
	UIDeferredMenuElement *years = [UIDeferredMenuElement elementWithUncachedProvider:^(void (^completion)(NSArray<UIMenuElement *> *)) {
		BSVersionPickerViewController *me = weakSelf;
		NSMutableSet *found = [NSMutableSet set];
		for (NSDictionary *v in me.versions) { NSInteger y = [me yearOf:[me infoOf:v]]; if (y) [found addObject:@(y)]; }
		if (me.yearFilter) [found addObject:@(me.yearFilter)];
		NSArray *sorted = [found.allObjects sortedArrayUsingSelector:@selector(compare:)];
		if (!me.oldestFirst) sorted = [[sorted reverseObjectEnumerator] allObjects];
		NSMutableArray *items = [NSMutableArray array];
		[items addObject:[me choice:BSL(@"All years") icon:nil on:me.yearFilter == 0 handler:^{ weakSelf.yearFilter = 0; refresh(); }]];
		for (NSNumber *y in sorted) {
			NSInteger year = y.integerValue;
			[items addObject:[me choice:[NSString stringWithFormat:@"%ld", (long)year] icon:nil on:me.yearFilter == year handler:^{ weakSelf.yearFilter = year; refresh(); }]];
		}
		// Tarihi henüz bilinmeyen sürümler varsa hepsini sorup yılları tamamlama seçeneği
		NSUInteger missing = 0;
		for (NSDictionary *v in me.versions) if (![me isSettled:v]) missing++;
		if (missing) {
			[items addObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[
				[UIAction actionWithTitle:BSLF(@"Look up all versions (%lu left)", (unsigned long)missing) image:[UIImage systemImageNamed:@"arrow.down.circle"] identifier:nil handler:^(UIAction *a) {
					[weakSelf lookUpAllVersions];
				}]]]];
		}
		completion(items);
	}];
	UIMenu *year = [UIMenu menuWithTitle:BSL(@"Year") image:[UIImage systemImageNamed:@"calendar"] identifier:nil options:0 children:@[years]];
	if (@available(iOS 15.0, *)) if (self.yearFilter) year.subtitle = [NSString stringWithFormat:@"%ld", (long)self.yearFilter];

	UIMenu *filters = [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[compat, arch, year]];
	UIMenu *view = [UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[
		[self choice:BSL(@"Only favorite versions") icon:@"star" on:self.favoritesOnly handler:^{ weakSelf.favoritesOnly = !weakSelf.favoritesOnly; refresh(); }],
		[self choice:BSL(@"Check code signatures automatically") icon:@"signature" on:[BSiTunesVersions autoSignatureCheck] handler:^{
			[BSiTunesVersions setAutoSignatureCheck:![BSiTunesVersions autoSignatureCheck]];
			// Açılınca görünen satırlar imzaları için yeniden sorulsun (tamam olanlar önbellekten gelir).
			[weakSelf.resolvedInfo removeAllObjects];
			[weakSelf.problems removeAllObjects];
			refresh();
		}],
		[self submenu:BSL(@"Sort") icon:@"arrow.up.arrow.down" children:@[
			[self choice:BSL(@"Newest first") icon:nil on:!self.oldestFirst handler:^{ weakSelf.oldestFirst = NO; refresh(); }],
			[self choice:BSL(@"Oldest first") icon:nil on:self.oldestFirst handler:^{ weakSelf.oldestFirst = YES; refresh(); }],
		]],
	]];
	NSMutableArray *sections = [NSMutableArray arrayWithObjects:filters, view, nil];
	BOOL active = [self needsVersionInfo] || self.favoritesOnly;
	if (active || self.oldestFirst) {
		[sections addObject:[UIMenu menuWithTitle:@"" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:@[
			[UIAction actionWithTitle:BSL(@"Reset filters") image:[UIImage systemImageNamed:@"arrow.counterclockwise"] identifier:nil handler:^(UIAction *a) {
				BSVersionPickerViewController *me = weakSelf;
				me.compatFilter = BSCompatFilterAll; me.archFilter = BSArchFilterAll; me.yearFilter = 0;
				me.favoritesOnly = NO; me.oldestFirst = NO;
				refresh();
			}]]]];
	}
	NSString *icon = active ? @"line.3.horizontal.decrease.circle.fill" : @"line.3.horizontal.decrease.circle";
	UIBarButtonItem *item = self.navigationItem.rightBarButtonItem;
	UIMenu *menu = [UIMenu menuWithTitle:@"" children:sections];
	if (item) { item.image = [UIImage systemImageNamed:icon]; item.menu = menu; }
	else self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:icon] menu:menu];
	self.navigationItem.rightBarButtonItem.accessibilityLabel = BSL(@"Filter");
}

// Tüm sürümlerin bilgisini sor (yıllar ve filtreler tam olsun). Önbellektekiler hemen gelir.
- (void)lookUpAllVersions
{
	for (NSDictionary *v in self.versions) if (![self isSettled:v]) [self resolveInfoIfNeeded:v];
	[self applyFilters];
}

#pragma mark - Tablo

- (NSArray<NSDictionary *> *)itemsInSection:(NSInteger)section
{
	if (section == BSPickerSectionFavorites) return [self isFiltering] ? @[] : self.favorites;
	return self.filtered;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
	return BSPickerSectionCount;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
	return [self itemsInSection:section].count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
	if (section == BSPickerSectionFavorites)
		return [self itemsInSection:section].count ? BSL(@"Favorite Versions") : nil;
	if (self.waitingCount)
		return BSLF(@"%lu / %lu versions · checking %lu more…", (unsigned long)self.filtered.count, (unsigned long)self.versions.count, (unsigned long)self.waitingCount);
	if ([self isFiltering])
		return [NSString stringWithFormat:BSL(@"%lu / %lu versions"), (unsigned long)self.filtered.count, (unsigned long)self.versions.count];
	return [NSString stringWithFormat:BSL(@"%lu versions found"), (unsigned long)self.versions.count];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
	if (section != BSPickerSectionAll || self.versions.count == 0) return nil;
	NSMutableArray *notes = [NSMutableArray array];
	if (self.filtered.count == 0 && [self isFiltering] && !self.waitingCount) [notes addObject:BSL(@"No versions match the filters.")];
	if ([self needsVersionInfo]) {
		[notes addObject:BSL(@"Filters use each version's own IPA information. Versions not looked up yet are checked now; those that were seen before come from the cache instantly.")];
		if (self.unknownCount) [notes addObject:BSLF(@"%lu versions whose information couldn't be found aren't shown. Pull down to try again, or reset the filters.", (unsigned long)self.unknownCount)];
	}
	if (self.appId > 0) [notes addObject:BSL(@"Swipe right on a version to add it to your favorites.")];
	if (self.sourceNote.length) [notes addObject:self.sourceNote];
	if (self.problems.count) [notes addObject:BSL(@"Pull down to try the unknown versions again. They can still be downloaded by their ID.")];
	[notes addObject:BSL(@"Version numbers, builds and dates are asked from iTunes as you scroll. They are read from each version's own IPA (its Info.plist), the same way ipatool does.")];
	[notes addObject:BSLF(@"Compatibility (minimum iOS, iPhone/iPad, 32/64-bit) is checked against this device (iOS %@) using each version's own IPA.", [BSCompat deviceOSVersion])];
	[notes addObject:[BSiTunesVersions autoSignatureCheck]
		? BSL(@"iOS 15 and later don't install versions with an old code signature. Signatures are checked together with the build and date by downloading only the end of each version's executable (usually under 2 MB). If that isn't possible, touch and hold the version and choose \"Check the code signature\".")
		: BSL(@"iOS 15 and later don't install versions with an old code signature. Touch and hold a version and choose \"Check the code signature\" to find out before downloading; versions you download as IPA are checked automatically.")];
	return [notes componentsJoinedByString:@"\n\n"];
}

// Alt satır: Build · ID · tarih · boyut
- (NSString *)detailTextFor:(NSDictionary *)v info:(NSDictionary *)info
{
	static NSDateFormatter *formatter;
	static NSString *formatterLanguage;
	NSString *language = [BSLocalization currentLanguage];
	if (!formatter || ![formatterLanguage isEqualToString:language]) {
		formatter = [NSDateFormatter new];
		formatter.locale = [NSLocale localeWithLocaleIdentifier:language];
		// Apple tarihleri UTC'ye göre verir; yerel saat dilimiyle göstermek gece yüklenen sürümleri bir gün kaydırıyordu.
		formatter.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
		formatter.dateStyle = NSDateFormatterMediumStyle;
		formatter.timeStyle = NSDateFormatterNoStyle;
		formatterLanguage = language;
	}
	NSMutableArray *parts = [NSMutableArray array];
	if (info[@"build"]) [parts addObject:BSLF(@"Build %@", info[@"build"])];
	[parts addObject:[NSString stringWithFormat:@"ID: %@", v[@"external_identifier"] ?: @"?"]];
	// IPA'nın Info.plist tarihi (ipatool ile aynı); yoksa paketin Last-Modified tarihi
	NSDate *date = [info[@"released"] isKindOfClass:[NSDate class]] ? info[@"released"] : info[@"uploaded"];
	if ([date isKindOfClass:[NSDate class]]) [parts addObject:BSDateTimeText(date)];   // saniyesiyle, yerel saat
	if ([info[@"size"] longLongValue] > 0)
		[parts addObject:[NSByteCountFormatter stringFromByteCount:[info[@"size"] longLongValue] countStyle:NSByteCountFormatterCountStyleFile]];
	return [parts componentsJoinedByString:@" · "];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
	UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"VersionCell" forIndexPath:indexPath];
	NSDictionary *v = [self itemsInSection:indexPath.section][indexPath.row];

	UIListContentConfiguration *content = [UIListContentConfiguration subtitleCellConfiguration];
	NSDictionary *info = [self infoOf:v];
	NSString *name = info[@"version"];
	BOOL failed = self.resolvedInfo[@([self versionIdOf:v])] && ![self.pendingNames containsObject:@([self versionIdOf:v])] && !name;
	BOOL newerOnly = !name && self.appId > 0 && [BSiTunesVersions isNewerOSOnlyVersion:[self versionIdOf:v] appId:self.appId];
	content.text = name ?: (failed ? (newerOnly ? BSL(@"Newer version (needs a newer iOS)") : BSL(@"Unknown version")) : BSL(@"Looking up version…"));
	NSString *detail = [self detailTextFor:v info:info];
	NSString *problem = failed ? self.problems[@([self versionIdOf:v])] : nil;
	NSString *secondary = problem.length ? [NSString stringWithFormat:@"%@\n%@", detail, problem] : detail;
	content.textProperties.font = [UIFont monospacedDigitSystemFontOfSize:16 weight:UIFontWeightMedium];
	content.secondaryTextProperties.color = [UIColor secondaryLabelColor];

	// Uyumluluk satırı: "Uyumlu · iOS 12.0+ · iPhone ve iPad · 64-bit" (renkli)
	NSString *compat = nil;
	BSCompatLevel level = [BSCompat evaluate:info summary:&compat reasons:NULL];
	if (compat.length) {
		UIFont *font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
		NSMutableAttributedString *text = [[NSMutableAttributedString alloc] initWithString:[secondary stringByAppendingString:@"\n"]
		                                                                         attributes:@{NSFontAttributeName: font, NSForegroundColorAttributeName: [UIColor secondaryLabelColor]}];
		UIColor *color = level == BSCompatNo ? [UIColor systemRedColor] : (level == BSCompatWarning ? [UIColor systemOrangeColor] : [UIColor systemGreenColor]);
		[text appendAttributedString:[[NSAttributedString alloc] initWithString:compat attributes:@{NSFontAttributeName: font, NSForegroundColorAttributeName: color}]];
		content.secondaryAttributedText = text;
	} else {
		content.secondaryText = secondary;
	}
	if ([self isFavorite:v]) {
		content.image = [UIImage systemImageNamed:@"star.fill"];
		content.imageProperties.tintColor = [UIColor systemYellowColor];
	} else if (level == BSCompatNo) {
		content.image = [UIImage systemImageNamed:@"exclamationmark.triangle.fill"];
		content.imageProperties.tintColor = [UIColor systemRedColor];
	}
	cell.contentConfiguration = content;
	// (i): sürümün bütün bilgileri; satırın kendisi: bu sürümü seç
	cell.accessoryType = UITableViewCellAccessoryDetailButton;
	return cell;
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView leadingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath
{
	if (self.appId <= 0) return nil;
	NSDictionary *v = [self itemsInSection:indexPath.section][indexPath.row];
	BOOL favorite = [self isFavorite:v];
	UIContextualAction *action = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
	                                                                     title:favorite ? BSL(@"Unfavorite") : BSL(@"Favorite")
	                                                                   handler:^(UIContextualAction *a, UIView *view, void (^done)(BOOL)) {
		done(YES);
		// Kaydırma animasyonu bitince tablo yenilensin.
		dispatch_async(dispatch_get_main_queue(), ^{ [self toggleFavorite:v]; });
	}];
	action.image = [UIImage systemImageNamed:favorite ? @"star.slash" : @"star.fill"];
	action.backgroundColor = favorite ? [UIColor systemGrayColor] : [UIColor systemYellowColor];
	UISwipeActionsConfiguration *config = [UISwipeActionsConfiguration configurationWithActions:@[action]];
	config.performsFirstActionWithFullSwipe = YES;
	return config;
}

- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath point:(CGPoint)point
{
	NSDictionary *v = [self itemsInSection:indexPath.section][indexPath.row];
	return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggested) {
		NSMutableArray *actions = [NSMutableArray array];
		if (self.appId > 0) {
			BOOL favorite = [self isFavorite:v];
			[actions addObject:[UIAction actionWithTitle:favorite ? BSL(@"Remove from Favorites") : BSL(@"Add to Favorites")
			                                       image:[UIImage systemImageNamed:favorite ? @"star.slash" : @"star"]
			                                  identifier:nil handler:^(UIAction *a) { [self toggleFavorite:v]; }]];
		}
		[actions addObject:[UIAction actionWithTitle:BSL(@"Details") image:[UIImage systemImageNamed:@"info.circle"] identifier:nil handler:^(UIAction *a) {
			[self showDetailsOf:v];
		}]];
		[actions addObject:[UIAction actionWithTitle:BSL(@"Copy version ID") image:[UIImage systemImageNamed:@"doc.on.doc"] identifier:nil handler:^(UIAction *a) {
			[UIPasteboard generalPasteboard].string = BSText(v[@"external_identifier"]) ?: @"";
		}]];
		if (self.appId > 0) {
			long long vid = [self versionIdOf:v];
			[actions addObject:[UIAction actionWithTitle:BSL(@"Copy download link") image:[UIImage systemImageNamed:@"link"] identifier:nil handler:^(UIAction *a) {
				[self bs_copyDownloadLinkForAppId:self.appId versionId:vid];
			}]];
		}
		if (self.appId > 0 && [self versionIdOf:v] > 0) {
			BOOL checked = [[self infoOf:v][@"sigChecked"] boolValue];
			UIAction *check = [UIAction actionWithTitle:checked ? BSL(@"Check the code signature again") : BSL(@"Check the code signature (iOS 15+)")
			                                      image:[UIImage systemImageNamed:@"signature"] identifier:nil handler:^(UIAction *a) {
				[self checkSignatureOf:v];
			}];
			if (@available(iOS 15.0, *)) check.subtitle = BSL(@"Downloads the app's executable once");
			[actions addObject:check];
		}
		if (self.problems[@([self versionIdOf:v])]) {
			[actions addObject:[UIAction actionWithTitle:BSL(@"Try again") image:[UIImage systemImageNamed:@"arrow.clockwise"] identifier:nil handler:^(UIAction *a) {
				[self retryVersion:v];
			}]];
		}
		return [UIMenu menuWithTitle:@"" children:actions];
	}];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
	[tableView deselectRowAtIndexPath:indexPath animated:YES];
	[self selectVersion:[self itemsInSection:indexPath.section][indexPath.row]];
}

- (void)tableView:(UITableView *)tableView accessoryButtonTappedForRowWithIndexPath:(NSIndexPath *)indexPath
{
	[self showDetailsOf:[self itemsInSection:indexPath.section][indexPath.row]];
}

// Sürümün bütün bilgileri (uyumluluk, imza, derleme, diller): kullanıcı karar vermeden önce yeterli bilgiyi görsün.
- (void)showDetailsOf:(NSDictionary *)v
{
	__weak typeof(self) weakSelf = self;
	long long vid = [self versionIdOf:v];
	BSVersionDetailViewController *detail = [[BSVersionDetailViewController alloc] initWithVersion:v appInfo:self.appInfo];
	detail.infoProvider = ^NSDictionary *{ return [weakSelf infoOf:v]; };
	detail.onChoose = ^{ [weakSelf selectVersion:v]; };
	if (self.appId > 0 && vid > 0) {
		detail.onCheckSignature = ^(void (^done)(void)) { [weakSelf checkSignatureOf:v completion:done]; };
		detail.onCopyLink = ^{ [weakSelf bs_copyDownloadLinkForAppId:weakSelf.appId versionId:vid]; };
	}
	[self.navigationController pushViewController:detail animated:YES];
}

- (void)selectVersion:(NSDictionary *)selected
{
	NSString *name = [self nameOf:selected];
	if (name && !selected[@"bundle_version"]) {
		NSMutableDictionary *named = [selected mutableCopy];
		named[@"bundle_version"] = name;
		selected = named;
	}
	BSVersionPickerCompletion completion = self.completion;
	void (^finish)(void) = ^{
		[self dismissViewControllerAnimated:YES completion:^{
			if (completion) completion(selected);
		}];
	};
	// Bu cihazda çalışmayacak bir sürüm seçildiyse önce uyar.
	NSArray *reasons = nil;
	if ([BSCompat evaluate:[self infoOf:selected] summary:NULL reasons:&reasons] == BSCompatNo) {
		NSString *message = [[reasons componentsJoinedByString:@"\n\n"] stringByAppendingFormat:@"\n\n%@", BSL(@"The App Store or the installer will probably refuse it, or the app may not open. Continue anyway?")];
		UIAlertController *alert = [UIAlertController alertControllerWithTitle:BSL(@"This version may not work on this device")
		                                                               message:message
		                                                        preferredStyle:UIAlertControllerStyleAlert];
		[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
		[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Continue") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) { finish(); }]];
		[self presentViewController:alert animated:YES completion:nil];
		return;
	}
	finish();
}

@end
