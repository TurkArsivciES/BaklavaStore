#import "BSAppPageViewController.h"
#import "BSRootViewController.h"
#import "BSStore.h"
#import "BSBackup.h"
#import "BSBackupsViewController.h"
#import "BSAppManager.h"
#import "BSFavorites.h"
#import "BSIconLoader.h"
#import "BSLocalization.h"
#import "BSPrivate.h"
#import "BSInstallWatcher.h"
#import "BSAppStoreHistory.h"
#import "BSVersionHistoryViewController.h"
#import "BSReviews.h"
#import "BSReviewsViewController.h"
#import "BSWriteReviewViewController.h"
#import "BSScreenshotStrip.h"

typedef NS_ENUM(NSInteger, BSPageRow) {
	BSPageRowInstalledVersion, BSPageRowStoreVersion, BSPageRowAllVersions,
	BSPageRowBackup, BSPageRowBackups, BSPageRowExport, BSPageRowFavorite,
	BSPageRowClearData, BSPageRowDeleteIPAs, BSPageRowUninstall,
	BSPageRowNotes,
	BSPageRowSeller, BSPageRowGenre, BSPageRowAge, BSPageRowMinOS, BSPageRowPrice, BSPageRowBundleId, BSPageRowAppId,
	BSPageRowHistoryAll,
	BSPageRowRatings, BSPageRowWriteReview,
	BSPageRowScreenshots, BSPageRowDescription, BSPageRowLanguages, BSPageRowDevices,
	BSPageRowHistoryBase = 1000,   // + sıra: App Store sürüm geçmişindeki öğe
};

static const NSUInteger kBSInlineHistory = 3;

@interface BSAppPageViewController ()
@property (nonatomic, copy) NSDictionary *app;           // birleşik bilgi: verilen + App Store'dan gelen
@property (nonatomic, weak) BSRootViewController *host;
@property (nonatomic, assign) BOOL loading;
@property (nonatomic, copy) NSString *loadError;
@property (nonatomic, assign) BOOL notesExpanded;
@property (nonatomic, assign) BOOL descriptionExpanded;
@property (nonatomic, assign) BOOL languagesExpanded;
@property (nonatomic, assign) BOOL devicesExpanded;
@property (nonatomic, strong) BSScreenshotStrip *screenshotStrip;
@property (nonatomic, copy) NSArray<NSDictionary *> *storeHistory;   // App Store sürüm geçmişi (sürüm, tarih, not)
@property (nonatomic, assign) BOOL historyRequested;
@property (nonatomic, strong) NSMutableSet<NSNumber *> *expandedHistory;
@property (nonatomic, copy) NSArray<NSDictionary *> *sections;   // @{title, footer, rows: [@(BSPageRow)]}
// Başlık
@property (nonatomic, strong) UIView *header;
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *sellerLabel;
@property (nonatomic, strong) UIButton *primaryButton;
@property (nonatomic, strong) UIButton *versionsButton;
@property (nonatomic, strong) UIStackView *infoStrip;
@end

@implementation BSAppPageViewController

- (instancetype)initWithApp:(NSDictionary *)app host:(BSRootViewController *)host
{
	if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {
		_app = [app copy];
		_host = host;
	}
	return self;
}

- (void)viewDidLoad
{
	[super viewDidLoad];
	self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
	[self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"Cell"];
	[self buildHeader];
	[self updateShareButton];
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refresh) name:BSInstallWatcherDidChangeNotification object:nil];
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refresh) name:UIApplicationWillEnterForegroundNotification object:nil];
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refresh) name:BSFavoritesDidChangeNotification object:nil];
	[self loadStoreInfo];
}

- (void)dealloc
{
	[[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewWillAppear:(BOOL)animated
{
	[super viewWillAppear:animated];
	[self refresh];
}

#pragma mark - Bilgiler

- (NSString *)bundleId { return self.app[@"bundleId"]; }
- (long long)appId { return [self.app[@"appId"] respondsToSelector:@selector(longLongValue)] ? [self.app[@"appId"] longLongValue] : 0; }

- (BOOL)isInstalled
{
	LSApplicationProxy *proxy = self.bundleId.length ? [NSClassFromString(@"LSApplicationProxy") applicationProxyForIdentifier:self.bundleId] : nil;
	return proxy.bundleURL != nil;
}

- (void)loadStoreInfo
{
	self.loading = YES;
	__weak typeof(self) weakSelf = self;
	void (^done)(NSDictionary *, NSString *) = ^(NSDictionary *info, NSString *errorMessage) {
		BSAppPageViewController *me = weakSelf;
		if (!me) return;
		me.loading = NO;
		if (info) {
			NSMutableDictionary *merged = [me.app mutableCopy];
			[merged addEntriesFromDictionary:info];
			me.app = merged;
			if ([BSFavorites isFavoriteApp:me.bundleId]) [BSFavorites updateFavoriteApp:me.bundleId withInfo:info];
		} else {
			me.loadError = errorMessage ?: BSL(@"The app wasn't found on the App Store of the chosen country.");
		}
		[me loadHistory];
		[me refresh];
	};
	if (self.appId > 0) [BSStore lookupAppForAppId:self.appId completion:done];
	else if (self.bundleId.length) [BSStore lookupAppForBundleId:self.bundleId completion:done];
	else done(nil, nil);
}

// App Store'daki sürüm geçmişi (notlar ve tarihler); ilk birkaçı sayfada, hepsi "Sürüm geçmişi" ekranında.
- (void)loadHistory
{
	if (self.historyRequested || self.appId <= 0) return;
	self.historyRequested = YES;
	__weak typeof(self) weakSelf = self;
	[BSAppStoreHistory fetchHistoryForAppId:self.appId completion:^(NSArray<NSDictionary *> *entries, NSString *errorMessage) {
		weakSelf.storeHistory = entries;
		[weakSelf refresh];
	}];
}

- (void)refresh
{
	if (!self.isViewLoaded) return;
	[self buildSections];
	[self updateHeader];
	[self.tableView reloadData];
}

#pragma mark - Başlık (simge, ad, düğmeler, bilgi şeridi)

- (UILabel *)label:(CGFloat)size weight:(UIFontWeight)weight color:(UIColor *)color
{
	UILabel *label = [UILabel new];
	label.font = [UIFont systemFontOfSize:size weight:weight];
	label.textColor = color;
	label.adjustsFontForContentSizeCategory = YES;
	return label;
}

- (UIButton *)capsule:(NSString *)title filled:(BOOL)filled action:(SEL)action
{
	UIButtonConfiguration *config = filled ? [UIButtonConfiguration filledButtonConfiguration] : [UIButtonConfiguration grayButtonConfiguration];
	config.title = title;
	config.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
	config.contentInsets = NSDirectionalEdgeInsetsMake(6, 18, 6, 18);
	config.titleTextAttributesTransformer = ^NSDictionary *(NSDictionary *attributes) {
		NSMutableDictionary *a = [attributes mutableCopy];
		a[NSFontAttributeName] = [UIFont systemFontOfSize:15 weight:UIFontWeightBold];
		return a;
	};
	UIButton *button = [UIButton buttonWithConfiguration:config primaryAction:nil];
	[button addTarget:self action:action forControlEvents:UIControlEventTouchUpInside];
	return button;
}

- (void)buildHeader
{
	self.header = [UIView new];

	self.iconView = [UIImageView new];
	self.iconView.translatesAutoresizingMaskIntoConstraints = NO;
	self.iconView.layer.cornerRadius = 24;
	self.iconView.layer.cornerCurve = kCACornerCurveContinuous;
	self.iconView.layer.masksToBounds = YES;
	self.iconView.layer.borderWidth = 0.5;
	self.iconView.layer.borderColor = [UIColor separatorColor].CGColor;
	self.iconView.contentMode = UIViewContentModeScaleAspectFill;

	self.nameLabel = [self label:22 weight:UIFontWeightBold color:[UIColor labelColor]];
	self.nameLabel.numberOfLines = 3;
	self.sellerLabel = [self label:15 weight:UIFontWeightRegular color:[UIColor secondaryLabelColor]];
	self.primaryButton = [self capsule:BSL(@"GET") filled:YES action:@selector(primaryTapped)];
	self.versionsButton = [self capsule:BSL(@"Versions") filled:NO action:@selector(versionsTapped)];

	UIStackView *buttons = [[UIStackView alloc] initWithArrangedSubviews:@[self.primaryButton, self.versionsButton, [UIView new]]];
	buttons.spacing = 8;
	buttons.alignment = UIStackViewAlignmentCenter;
	UIStackView *texts = [[UIStackView alloc] initWithArrangedSubviews:@[self.nameLabel, self.sellerLabel, buttons]];
	texts.axis = UILayoutConstraintAxisVertical;
	texts.spacing = 4;
	[texts setCustomSpacing:12 afterView:self.sellerLabel];
	UIStackView *top = [[UIStackView alloc] initWithArrangedSubviews:@[self.iconView, texts]];
	top.spacing = 16;
	top.alignment = UIStackViewAlignmentCenter;

	self.infoStrip = [UIStackView new];
	self.infoStrip.distribution = UIStackViewDistributionFillEqually;

	UIStackView *all = [[UIStackView alloc] initWithArrangedSubviews:@[top, self.infoStrip]];
	all.axis = UILayoutConstraintAxisVertical;
	all.spacing = 18;
	all.translatesAutoresizingMaskIntoConstraints = NO;
	[self.header addSubview:all];
	[NSLayoutConstraint activateConstraints:@[
		[self.iconView.widthAnchor constraintEqualToConstant:108],
		[self.iconView.heightAnchor constraintEqualToConstant:108],
		[all.topAnchor constraintEqualToAnchor:self.header.topAnchor constant:12],
		[all.leadingAnchor constraintEqualToAnchor:self.header.layoutMarginsGuide.leadingAnchor],
		[all.trailingAnchor constraintEqualToAnchor:self.header.layoutMarginsGuide.trailingAnchor],
		[all.bottomAnchor constraintEqualToAnchor:self.header.bottomAnchor constant:-8],
	]];
	self.header.preservesSuperviewLayoutMargins = YES;
	self.tableView.tableHeaderView = self.header;
}

// Tablo başlığının yüksekliği içeriğe göre ayarlanır.
- (void)viewDidLayoutSubviews
{
	[super viewDidLayoutSubviews];
	UIView *header = self.tableView.tableHeaderView;
	if (!header) return;
	CGFloat width = self.tableView.bounds.size.width;
	CGSize size = [header systemLayoutSizeFittingSize:CGSizeMake(width, 0) withHorizontalFittingPriority:UILayoutPriorityRequired verticalFittingPriority:UILayoutPriorityFittingSizeLevel];
	if (fabs(header.frame.size.height - size.height) > 0.5 || fabs(header.frame.size.width - width) > 0.5) {
		header.frame = CGRectMake(0, 0, width, size.height);
		self.tableView.tableHeaderView = header;
	}
}

- (UIView *)infoColumnCaption:(NSString *)caption value:(NSString *)value detail:(NSString *)detail
{
	UILabel *c = [self label:11 weight:UIFontWeightSemibold color:[UIColor secondaryLabelColor]];
	c.text = caption.uppercaseString;
	UILabel *v = [self label:20 weight:UIFontWeightBold color:[UIColor labelColor]];
	v.text = value;
	v.adjustsFontSizeToFitWidth = YES;
	v.minimumScaleFactor = 0.6;
	UILabel *d = [self label:11 weight:UIFontWeightRegular color:[UIColor secondaryLabelColor]];
	d.text = detail ?: @" ";
	UIStackView *column = [[UIStackView alloc] initWithArrangedSubviews:@[c, v, d]];
	column.axis = UILayoutConstraintAxisVertical;
	column.alignment = UIStackViewAlignmentCenter;
	column.spacing = 3;
	column.isAccessibilityElement = YES;
	column.accessibilityLabel = [NSString stringWithFormat:@"%@: %@ %@", caption, value, detail ?: @""];
	return column;
}

- (NSString *)compactCount:(long long)count
{
	NSNumberFormatter *f = [NSNumberFormatter new];
	f.locale = [NSLocale localeWithLocaleIdentifier:[BSLocalization currentLanguage]];
	f.maximumFractionDigits = 1;
	if (count >= 1000000) return BSLF(@"%@M", [f stringFromNumber:@(count / 1000000.0)]);
	if (count >= 1000) return BSLF(@"%@K", [f stringFromNumber:@(count / 1000.0)]);
	return [f stringFromNumber:@(count)];
}

- (void)updateHeader
{
	NSDictionary *app = self.app;
	self.title = app[@"name"];
	self.nameLabel.text = app[@"name"] ?: self.bundleId;
	self.sellerLabel.text = app[@"seller"] ?: (self.loading ? BSL(@"Loading…") : self.bundleId);

	UIImage *icon = [self isInstalled] ? BSInstalledAppIcon(self.bundleId) : nil;
	NSString *url = app[@"artworkURL512"] ?: app[@"artworkURL"];
	if (!icon) icon = BSCachedRemoteIcon(url);
	if (!icon && url.length) {
		__weak typeof(self) weakSelf = self;
		BSLoadRemoteIcon(url, ^(UIImage *image) { if (image) weakSelf.iconView.image = image; });
	}
	self.iconView.image = icon ?: BSPlaceholderIcon();

	BOOL installed = [self isInstalled];
	NSString *status = [BSInstallWatcher statusTextForBundleId:self.bundleId];
	UIButtonConfiguration *config = self.primaryButton.configuration;
	config.title = status ?: (installed ? BSL(@"OPEN") : BSL(@"GET"));
	self.primaryButton.configuration = config;
	self.primaryButton.enabled = !status && (installed || self.appId > 0);
	self.versionsButton.enabled = self.appId > 0 || self.bundleId.length > 0;

	// Bilgi şeridi: puan · yaş · kategori · boyut (bilinmeyenler gösterilmez)
	for (UIView *v in self.infoStrip.arrangedSubviews) [v removeFromSuperview];
	NSMutableArray *columns = [NSMutableArray array];
	if ([app[@"ratingCount"] longLongValue] > 0) {
		NSNumberFormatter *f = [NSNumberFormatter new];
		f.locale = [NSLocale localeWithLocaleIdentifier:[BSLocalization currentLanguage]];
		f.minimumFractionDigits = 1; f.maximumFractionDigits = 1;
		double rating = [app[@"rating"] doubleValue];
		NSMutableString *stars = [NSMutableString string];
		for (int i = 1; i <= 5; i++) [stars appendString:rating >= i - 0.25 ? @"★" : @"☆"];
		[columns addObject:[self infoColumnCaption:BSLF(@"%@ ratings", [self compactCount:[app[@"ratingCount"] longLongValue]]) value:[f stringFromNumber:@(rating)] detail:stars]];
	}
	if ([app[@"ageRating"] length]) [columns addObject:[self infoColumnCaption:BSL(@"Age") value:app[@"ageRating"] detail:BSL(@"Years old")]];
	if ([app[@"genre"] length]) [columns addObject:[self infoColumnCaption:BSL(@"Category") value:app[@"genre"] detail:nil]];
	if ([app[@"sizeBytes"] longLongValue] > 0) {
		NSString *size = [NSByteCountFormatter stringFromByteCount:[app[@"sizeBytes"] longLongValue] countStyle:NSByteCountFormatterCountStyleFile];
		NSRange space = [size rangeOfString:@" " options:NSBackwardsSearch];
		[columns addObject:[self infoColumnCaption:BSL(@"Size") value:space.location != NSNotFound ? [size substringToIndex:space.location] : size
		                                     detail:space.location != NSNotFound ? [size substringFromIndex:space.location + 1] : nil]];
	}
	for (UIView *column in columns) [self.infoStrip addArrangedSubview:column];
	self.infoStrip.hidden = columns.count == 0;
	[self.view setNeedsLayout];
}

- (void)updateShareButton
{
	__weak typeof(self) weakSelf = self;
	UIDeferredMenuElement *items = [UIDeferredMenuElement elementWithUncachedProvider:^(void (^completion)(NSArray<UIMenuElement *> *)) {
		BSAppPageViewController *me = weakSelf;
		NSMutableArray *actions = [NSMutableArray array];
		NSString *link = me.app[@"storeURL"] ?: (me.appId > 0 ? [NSString stringWithFormat:@"https://apps.apple.com/app/id%lld", me.appId] : nil);
		if (me.appId > 0) {
			[actions addObject:[UIAction actionWithTitle:BSL(@"Open in the App Store") image:[UIImage systemImageNamed:@"bag"] identifier:nil handler:^(UIAction *a) {
				NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"itms-apps://apps.apple.com/app/id%lld", weakSelf.appId]];
				[[UIApplication sharedApplication] openURL:url options:@{} completionHandler:nil];
			}]];
		}
		if (link) {
			[actions addObject:[UIAction actionWithTitle:BSL(@"Share link") image:[UIImage systemImageNamed:@"square.and.arrow.up"] identifier:nil handler:^(UIAction *a) {
				UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL URLWithString:link]] applicationActivities:nil];
				share.popoverPresentationController.barButtonItem = weakSelf.navigationItem.rightBarButtonItem;
				[weakSelf presentViewController:share animated:YES completion:nil];
			}]];
		}
		completion(actions);
	}];
	UIBarButtonItem *item = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"square.and.arrow.up"] menu:[UIMenu menuWithTitle:@"" children:@[items]]];
	item.accessibilityLabel = BSL(@"Share");
	self.navigationItem.rightBarButtonItem = item;
}

#pragma mark - Düğmeler

- (void)primaryTapped
{
	if ([self isInstalled]) {
		[BSAppManager openBundleId:self.bundleId];
	} else if (self.appId > 0) {
		[self.host startDownloadForApp:self.app versionId:0 label:BSL(@"latest version")];
	}
}

- (void)versionsTapped
{
	if (self.appId > 0) [self.host showVersionListForApp:self.app];
	else [self.host lookupAndChooseVersionForApp:self.app fromView:self.versionsButton];
}

#pragma mark - Bölümler

- (void)buildSections
{
	BOOL installed = [self isInstalled];
	NSMutableArray *sections = [NSMutableArray array];
	NSMutableArray *versions = [NSMutableArray array];
	if (installed) [versions addObject:@(BSPageRowInstalledVersion)];
	if (self.app[@"version"]) [versions addObject:@(BSPageRowStoreVersion)];
	[versions addObject:@(BSPageRowAllVersions)];
	if (self.appId > 0) [versions addObject:@(BSPageRowHistoryAll)];
	[sections addObject:@{@"title": BSL(@"Versions"), @"rows": versions,
	                      @"footer": self.loadError ?: BSL(@"The version list, compatibility and code signature of each version come from Apple.")}];

	// App Store'daki görseller ve açıklama
	if ([self.app[@"screenshots"] count] || [self.app[@"ipadScreenshots"] count])
		[sections addObject:@{@"title": BSL(@"Preview"), @"rows": @[@(BSPageRowScreenshots)],
		                      @"footer": BSL(@"Screenshots of the current version on the App Store. Older versions may look different.")}];
	if ([self.app[@"appDescription"] length])
		[sections addObject:@{@"title": BSL(@"Description"), @"rows": @[@(BSPageRowDescription)]}];

	NSMutableArray *actions = [NSMutableArray array];
	if (installed) [actions addObjectsFromArray:@[@(BSPageRowBackup), @(BSPageRowBackups), @(BSPageRowExport)]];
	[actions addObject:@(BSPageRowFavorite)];
	[sections addObject:@{@"title": BSL(@"App Actions"), @"rows": actions}];
	if (installed) {
		NSMutableArray *danger = [NSMutableArray arrayWithObject:@(BSPageRowClearData)];
		if ([BSAppManager cachedIPACountForBundleId:self.bundleId] > 0) [danger addObject:@(BSPageRowDeleteIPAs)];
		[danger addObject:@(BSPageRowUninstall)];
		[sections addObject:@{@"rows": danger, @"footer": BSL(@"Deleting asks first and offers to back up the data.")}];
	}
	if (self.storeHistory.count) {
		NSMutableArray *history = [NSMutableArray array];
		for (NSUInteger i = 0; i < MIN(self.storeHistory.count, kBSInlineHistory); i++) [history addObject:@(BSPageRowHistoryBase + i)];
		[sections addObject:@{@"title": BSL(@"What's New"), @"rows": history,
		                      @"footer": BSL(@"From the app's App Store page. \"Version History\" shows all of it together with the versions on Apple's server.")}];
	} else if ([self.app[@"releaseNotes"] length]) {
		[sections addObject:@{@"title": BSL(@"What's New"), @"rows": @[@(BSPageRowNotes)]}];
	}

	if (self.appId > 0)
		[sections addObject:@{@"title": BSL(@"Ratings & Reviews"), @"rows": @[@(BSPageRowRatings), @(BSPageRowWriteReview)]}];

	NSMutableArray *info = [NSMutableArray array];
	if (self.app[@"seller"]) [info addObject:@(BSPageRowSeller)];
	if (self.app[@"genre"]) [info addObject:@(BSPageRowGenre)];
	if (self.app[@"ageRating"]) [info addObject:@(BSPageRowAge)];
	if (self.app[@"minOS"]) [info addObject:@(BSPageRowMinOS)];
	if ([self.app[@"devices"] count]) [info addObject:@(BSPageRowDevices)];
	if ([self.app[@"languages"] count]) [info addObject:@(BSPageRowLanguages)];
	if (self.appId > 0) [info addObject:@(BSPageRowPrice)];
	[info addObject:@(BSPageRowBundleId)];
	if (self.appId > 0) [info addObject:@(BSPageRowAppId)];
	[sections addObject:@{@"title": BSL(@"Information"), @"rows": info}];
	self.sections = sections;
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return self.sections.count; }
- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section { return [self.sections[section][@"rows"] count]; }
- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section { return self.sections[section][@"title"]; }
- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section { return self.sections[section][@"footer"]; }

- (BSPageRow)rowAt:(NSIndexPath *)indexPath { return (BSPageRow)[self.sections[indexPath.section][@"rows"][indexPath.row] integerValue]; }

- (NSString *)dateText:(NSString *)iso
{
	NSDate *date = iso ? [[NSISO8601DateFormatter new] dateFromString:iso] : nil;
	if (!date) return nil;
	return BSDateText(date);
}

#pragma mark - Diller ve cihazlar

// "EN" → "İngilizce" (BaklavaStore'un dilinde); o dil en başta
- (NSArray<NSString *> *)languageNames
{
	NSString *preferred = [BSLocalization currentLanguage].lowercaseString;
	NSLocale *locale = [NSLocale localeWithLocaleIdentifier:preferred];
	NSMutableArray *first = [NSMutableArray array], *rest = [NSMutableArray array];
	for (NSString *code in self.app[@"languages"]) {
		NSString *lower = code.lowercaseString;
		NSString *name = [locale localizedStringForLanguageCode:lower] ?: code;
		name = [name stringByReplacingCharactersInRange:NSMakeRange(0, MIN((NSUInteger)1, name.length)) withString:[[name substringToIndex:MIN((NSUInteger)1, name.length)] uppercaseStringWithLocale:locale]];
		if ([lower isEqualToString:preferred]) [first addObject:name]; else [rest addObject:name];
	}
	[rest sortUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
	return [first arrayByAddingObjectsFromArray:rest];
}

// Apple'ın model listesinden aileler: iPhone, iPad, iPod touch, Mac, Apple Watch, Apple TV, Apple Vision
- (NSArray<NSString *> *)deviceFamilies
{
	NSArray *families = @[@[@"iPhone", @"iPhone"], @[@"iPad", @"iPad"], @[@"iPod", @"iPod touch"], @[@"Mac", BSL(@"Mac (Apple silicon)")],
	                      @[@"Watch", @"Apple Watch"], @[@"AppleTV", @"Apple TV"], @[@"Reality", @"Apple Vision"], @[@"Vision", @"Apple Vision"]];
	NSMutableArray *found = [NSMutableArray array];
	for (NSArray *f in families) {
		for (NSString *d in self.app[@"devices"]) {
			if ([d hasPrefix:f[0]] && ![found containsObject:f[1]]) { [found addObject:f[1]]; break; }
		}
	}
	return found;
}

// "iPadAir2Cellular-iPadAir2Cellular" → "iPadAir2Cellular"
- (NSArray<NSString *> *)deviceModels
{
	NSMutableArray *models = [NSMutableArray array];
	for (NSString *d in self.app[@"devices"]) {
		NSString *name = [d componentsSeparatedByString:@"-"].firstObject;
		if (name.length && ![models containsObject:name]) [models addObject:name];
	}
	return models;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
	UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Cell" forIndexPath:indexPath];
	UIListContentConfiguration *content = [UIListContentConfiguration valueCellConfiguration];
	cell.accessoryType = UITableViewCellAccessoryNone;
	cell.selectionStyle = UITableViewCellSelectionStyleDefault;
	NSString *bundleId = self.bundleId;
	NSInteger raw = [self rowAt:indexPath];
	if (raw >= BSPageRowHistoryBase) {
		NSUInteger i = (NSUInteger)(raw - BSPageRowHistoryBase);
		NSDictionary *e = i < self.storeHistory.count ? self.storeHistory[i] : @{};
		BOOL expanded = [self.expandedHistory containsObject:@(i)];
		content = [UIListContentConfiguration subtitleCellConfiguration];
		NSString *date = e[@"date"] ? BSDateText(e[@"date"]) : nil;
		content.text = date ? BSLF(@"Version %@ · %@", e[@"version"], date) : BSLF(@"Version %@", e[@"version"]);
		content.textProperties.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
		content.textProperties.color = [UIColor secondaryLabelColor];
		content.secondaryText = [e[@"notes"] length] ? e[@"notes"] : BSL(@"No notes for this version.");
		content.secondaryTextProperties.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
		content.secondaryTextProperties.color = [e[@"notes"] length] ? [UIColor labelColor] : [UIColor tertiaryLabelColor];
		content.secondaryTextProperties.numberOfLines = expanded ? 0 : 4;
		content.textToSecondaryTextVerticalPadding = 6;
		cell.contentConfiguration = content;
		return cell;
	}
	if (raw == BSPageRowScreenshots) {
		UITableViewCell *strip = [tableView dequeueReusableCellWithIdentifier:@"Screenshots"];
		if (!strip) {
			strip = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"Screenshots"];
			strip.selectionStyle = UITableViewCellSelectionStyleNone;
			if (!self.screenshotStrip) {
				self.screenshotStrip = [BSScreenshotStrip new];
				__weak typeof(self) weakSelf = self;
				self.screenshotStrip.onTap = ^(NSArray<NSString *> *urls, NSUInteger index) {
					[weakSelf presentViewController:[[BSScreenshotViewer alloc] initWithURLs:urls index:index] animated:YES completion:nil];
				};
			}
			BSScreenshotStrip *v = self.screenshotStrip;
			[v removeFromSuperview];
			v.translatesAutoresizingMaskIntoConstraints = NO;
			[strip.contentView addSubview:v];
			[NSLayoutConstraint activateConstraints:@[
				[v.topAnchor constraintEqualToAnchor:strip.contentView.topAnchor constant:12],
				[v.bottomAnchor constraintEqualToAnchor:strip.contentView.bottomAnchor constant:-12],
				[v.leadingAnchor constraintEqualToAnchor:strip.contentView.leadingAnchor],
				[v.trailingAnchor constraintEqualToAnchor:strip.contentView.trailingAnchor],
			]];
		}
		[self.screenshotStrip setPhoneURLs:self.app[@"screenshots"] padURLs:self.app[@"ipadScreenshots"]];
		return strip;
	}
	switch ((BSPageRow)raw) {
		case BSPageRowDescription:
			content = [UIListContentConfiguration subtitleCellConfiguration];
			content.text = nil;
			content.secondaryText = self.app[@"appDescription"];
			content.secondaryTextProperties.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
			content.secondaryTextProperties.color = [UIColor labelColor];
			content.secondaryTextProperties.numberOfLines = self.descriptionExpanded ? 0 : 6;
			cell.selectionStyle = self.descriptionExpanded ? UITableViewCellSelectionStyleNone : UITableViewCellSelectionStyleDefault;
			break;
		case BSPageRowLanguages: {
			NSArray *names = [self languageNames];
			content = [UIListContentConfiguration subtitleCellConfiguration];
			content.text = BSLF(@"Languages (%lu)", (unsigned long)names.count);
			if (self.languagesExpanded || names.count <= 3) content.secondaryText = [names componentsJoinedByString:@", "];
			else content.secondaryText = BSLF(@"%@ and %lu more", [[names subarrayWithRange:NSMakeRange(0, 3)] componentsJoinedByString:@", "], (unsigned long)(names.count - 3));
			content.secondaryTextProperties.color = [UIColor secondaryLabelColor];
			content.secondaryTextProperties.numberOfLines = 0;
			content.image = [UIImage systemImageNamed:@"globe"];
			cell.selectionStyle = names.count > 3 ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
			break;
		}
		case BSPageRowDevices: {
			NSArray *families = [self deviceFamilies];
			NSArray *models = [self deviceModels];
			content = [UIListContentConfiguration subtitleCellConfiguration];
			content.text = BSL(@"Supported devices");
			NSString *summary = families.count ? [families componentsJoinedByString:@" · "] : BSL(@"Unknown");
			content.secondaryText = self.devicesExpanded
				? [NSString stringWithFormat:@"%@\n\n%@", summary, [models componentsJoinedByString:@", "]]
				: BSLF(@"%@ · %lu models", summary, (unsigned long)models.count);
			content.secondaryTextProperties.color = [UIColor secondaryLabelColor];
			content.secondaryTextProperties.numberOfLines = 0;
			content.image = [UIImage systemImageNamed:@"ipad.and.iphone"];
			break;
		}
		case BSPageRowScreenshots: break;   // yukarıda ayrı hücre
		case BSPageRowInstalledVersion:
			content.text = BSL(@"Installed version");
			content.secondaryText = [BSBackup installedVersionForBundleId:bundleId] ?: BSL(@"Unknown");
			cell.selectionStyle = UITableViewCellSelectionStyleNone;
			break;
		case BSPageRowStoreVersion: {
			content.text = BSL(@"On the App Store");
			NSString *date = [self dateText:self.app[@"versionDate"]];
			content.secondaryText = date ? [NSString stringWithFormat:@"%@ · %@", self.app[@"version"], date] : self.app[@"version"];
			cell.selectionStyle = UITableViewCellSelectionStyleNone;
			break;
		}
		case BSPageRowHistoryAll:
			content = [UIListContentConfiguration subtitleCellConfiguration];
			content.text = BSL(@"Version History");
			content.secondaryText = BSL(@"App Store and server, with dates and notes");
			content.secondaryTextProperties.color = [UIColor secondaryLabelColor];
			content.image = [UIImage systemImageNamed:@"text.book.closed"];
			cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
			break;
		case BSPageRowRatings: {
			content = [UIListContentConfiguration subtitleCellConfiguration];
			long long count = [self.app[@"ratingCount"] longLongValue];
			if (count > 0) {
				double rating = [self.app[@"rating"] doubleValue];
				content.text = [NSString stringWithFormat:@"%.1f  %@", rating, [BSReviews starsForRating:rating]];
				content.textProperties.font = [UIFont systemFontOfSize:20 weight:UIFontWeightBold];
				content.secondaryText = BSLF(@"%lld ratings · reviews from any country", count);
			} else {
				content.text = BSL(@"Reviews");
				content.secondaryText = BSL(@"Reviews from any country");
			}
			content.secondaryTextProperties.color = [UIColor secondaryLabelColor];
			cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
			break;
		}
		case BSPageRowWriteReview:
			content = [UIListContentConfiguration cellConfiguration];
			content.text = BSL(@"Write a Review");
			content.textProperties.color = self.view.tintColor;
			content.image = [UIImage systemImageNamed:@"square.and.pencil"];
			break;
		case BSPageRowHistoryBase:
			break;
		case BSPageRowAllVersions:
			content = [UIListContentConfiguration cellConfiguration];
			content.text = BSL(@"All versions");
			content.image = [UIImage systemImageNamed:@"clock.arrow.circlepath"];
			cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
			break;
		case BSPageRowBackup:
			content = [UIListContentConfiguration cellConfiguration];
			content.text = BSL(@"Back up data");
			content.image = [UIImage systemImageNamed:@"externaldrive.badge.plus"];
			break;
		case BSPageRowBackups: {
			NSUInteger count = [[BSBackup allBackups] filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"bundleId == %@", bundleId]].count;
			content.text = BSL(@"Backups");
			content.secondaryText = [NSString stringWithFormat:@"%lu", (unsigned long)count];
			content.image = [UIImage systemImageNamed:@"archivebox"];
			cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
			break;
		}
		case BSPageRowExport:
			content = [UIListContentConfiguration cellConfiguration];
			content.text = BSL(@"Export as IPA");
			content.image = [UIImage systemImageNamed:@"square.and.arrow.down"];
			break;
		case BSPageRowFavorite: {
			BOOL favorite = [BSFavorites isFavoriteApp:bundleId];
			content = [UIListContentConfiguration cellConfiguration];
			content.text = favorite ? BSL(@"Remove from Favorites") : BSL(@"Add to Favorites");
			content.image = [UIImage systemImageNamed:favorite ? @"star.slash" : @"star"];
			content.imageProperties.tintColor = [UIColor systemYellowColor];
			break;
		}
		case BSPageRowClearData:
			content = [UIListContentConfiguration cellConfiguration];
			content.text = BSL(@"Clear all app data");
			content.image = [UIImage systemImageNamed:@"arrow.counterclockwise"];
			content.textProperties.color = [UIColor systemRedColor];
			content.imageProperties.tintColor = [UIColor systemRedColor];
			break;
		case BSPageRowDeleteIPAs:
			content = [UIListContentConfiguration cellConfiguration];
			content.text = BSLF(@"Delete saved IPAs (%lu)", (unsigned long)[BSAppManager cachedIPACountForBundleId:bundleId]);
			content.image = [UIImage systemImageNamed:@"doc.badge.minus"];
			content.textProperties.color = [UIColor systemRedColor];
			content.imageProperties.tintColor = [UIColor systemRedColor];
			break;
		case BSPageRowUninstall:
			content = [UIListContentConfiguration cellConfiguration];
			content.text = BSL(@"Delete app");
			content.image = [UIImage systemImageNamed:@"trash"];
			content.textProperties.color = [UIColor systemRedColor];
			content.imageProperties.tintColor = [UIColor systemRedColor];
			break;
		case BSPageRowNotes: {
			content = [UIListContentConfiguration subtitleCellConfiguration];
			NSString *date = [self dateText:self.app[@"versionDate"]];
			content.text = date ? BSLF(@"Version %@ · %@", self.app[@"version"] ?: @"?", date) : BSLF(@"Version %@", self.app[@"version"] ?: @"?");
			content.textProperties.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
			content.textProperties.color = [UIColor secondaryLabelColor];
			content.secondaryText = self.app[@"releaseNotes"];
			content.secondaryTextProperties.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
			content.secondaryTextProperties.color = [UIColor labelColor];
			content.secondaryTextProperties.numberOfLines = self.notesExpanded ? 0 : 5;
			content.textToSecondaryTextVerticalPadding = 6;
			cell.selectionStyle = self.notesExpanded ? UITableViewCellSelectionStyleNone : UITableViewCellSelectionStyleDefault;
			break;
		}
		case BSPageRowSeller: content.text = BSL(@"Developer"); content.secondaryText = self.app[@"seller"]; cell.selectionStyle = UITableViewCellSelectionStyleNone; break;
		case BSPageRowGenre: content.text = BSL(@"Category"); content.secondaryText = self.app[@"genre"]; cell.selectionStyle = UITableViewCellSelectionStyleNone; break;
		case BSPageRowAge: content.text = BSL(@"Age Rating"); content.secondaryText = self.app[@"ageRating"]; cell.selectionStyle = UITableViewCellSelectionStyleNone; break;
		case BSPageRowMinOS: content.text = BSL(@"Latest version needs"); content.secondaryText = [@"iOS " stringByAppendingString:self.app[@"minOS"]]; cell.selectionStyle = UITableViewCellSelectionStyleNone; break;
		case BSPageRowPrice: content.text = BSL(@"Price"); content.secondaryText = [self.app[@"paid"] boolValue] ? (self.app[@"price"] ?: BSL(@"Paid")) : BSL(@"Free"); cell.selectionStyle = UITableViewCellSelectionStyleNone; break;
		case BSPageRowBundleId: content.text = @"Bundle ID"; content.secondaryText = bundleId; cell.selectionStyle = UITableViewCellSelectionStyleNone; break;
		case BSPageRowAppId: content.text = BSL(@"App Store ID"); content.secondaryText = [NSString stringWithFormat:@"%lld", self.appId]; cell.selectionStyle = UITableViewCellSelectionStyleNone; break;
	}
	cell.contentConfiguration = content;
	return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
	[tableView deselectRowAtIndexPath:indexPath animated:YES];
	UIView *cellView = [tableView cellForRowAtIndexPath:indexPath];
	NSDictionary *app = self.app;
	BSRootViewController *host = self.host;
	NSInteger raw = [self rowAt:indexPath];
	if (raw >= BSPageRowHistoryBase) {
		if (!self.expandedHistory) self.expandedHistory = [NSMutableSet set];
		NSNumber *i = @(raw - BSPageRowHistoryBase);
		if ([self.expandedHistory containsObject:i]) [self.expandedHistory removeObject:i]; else [self.expandedHistory addObject:i];
		[tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationAutomatic];
		return;
	}
	switch ((BSPageRow)raw) {
		case BSPageRowHistoryAll: {
			NSMutableDictionary *app = [self.app mutableCopy];
			[self.navigationController pushViewController:[[BSVersionHistoryViewController alloc] initWithApp:app host:self.host] animated:YES];
			break;
		}
		case BSPageRowRatings:
			[self.navigationController pushViewController:[[BSReviewsViewController alloc] initWithApp:self.app] animated:YES];
			break;
		case BSPageRowWriteReview: [BSWriteReviewViewController presentForApp:self.app from:self]; break;
		case BSPageRowAllVersions: [self versionsTapped]; break;
		case BSPageRowBackup: [host backupApp:app]; break;
		case BSPageRowBackups: [self.navigationController pushViewController:[[BSBackupsViewController alloc] initWithBundleId:self.bundleId] animated:YES]; break;
		case BSPageRowExport: [host chooseIPAExportForApp:app fromView:cellView]; break;
		case BSPageRowFavorite: [host toggleFavoriteApp:app]; [self refresh]; break;
		case BSPageRowClearData: [host confirmClearDataForApp:app]; break;
		case BSPageRowDeleteIPAs: [host confirmDeleteCachedIPAsForApp:app count:[BSAppManager cachedIPACountForBundleId:self.bundleId]]; break;
		case BSPageRowUninstall: [host confirmUninstallApp:app]; break;
		case BSPageRowDescription:
			if (!self.descriptionExpanded) {
				self.descriptionExpanded = YES;
				[tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationAutomatic];
			}
			break;
		case BSPageRowLanguages:
			self.languagesExpanded = !self.languagesExpanded;
			[tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationAutomatic];
			break;
		case BSPageRowDevices:
			self.devicesExpanded = !self.devicesExpanded;
			[tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationAutomatic];
			break;
		case BSPageRowNotes:
			if (!self.notesExpanded) {
				self.notesExpanded = YES;
				[tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationAutomatic];
			}
			break;
		default: break;
	}
}

// Bilgi satırlarını basılı tutup kopyalama
- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath point:(CGPoint)point
{
	UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
	UIListContentConfiguration *content = [cell.contentConfiguration isKindOfClass:[UIListContentConfiguration class]] ? (UIListContentConfiguration *)cell.contentConfiguration : nil;
	NSString *value = content.secondaryText;
	if (!value.length || [self rowAt:indexPath] == BSPageRowBackups) return nil;
	return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggested) {
		return [UIMenu menuWithTitle:@"" children:@[[UIAction actionWithTitle:BSL(@"Copy") image:[UIImage systemImageNamed:@"doc.on.doc"] identifier:nil handler:^(UIAction *a) {
			[UIPasteboard generalPasteboard].string = value;
		}]]];
	}];
}

@end
