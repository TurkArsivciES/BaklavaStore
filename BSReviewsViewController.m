#import "BSReviewsViewController.h"
#import "BSReviews.h"
#import "BSStore.h"
#import "BSLocalization.h"
#import "BSWriteReviewViewController.h"

typedef NS_ENUM(NSInteger, BSReviewsSection) { BSReviewsSectionSummary, BSReviewsSectionList };

@interface BSReviewsViewController ()
@property (nonatomic, copy) NSDictionary *app;
@property (nonatomic, copy) NSString *country;
@property (nonatomic, assign) BSReviewSort sort;
@property (nonatomic, assign) NSInteger starFilter;            // 0: hepsi, 1–5: o yıldız
@property (nonatomic, strong) NSMutableArray<NSDictionary *> *reviews;
@property (nonatomic, copy) NSArray<NSDictionary *> *visible;
@property (nonatomic, assign) NSUInteger loadedPages;
@property (nonatomic, assign) BOOL loading;
@property (nonatomic, assign) BOOL finished;                   // başka sayfa yok
@property (nonatomic, copy) NSString *problem;
@property (nonatomic, assign) NSUInteger generation;           // ülke/sıralama değişince eski cevaplar atılır
@property (nonatomic, copy) NSDictionary *countryApp;          // seçilen ülkedeki puan özeti
@property (nonatomic, assign) BOOL countryChecked;
@property (nonatomic, strong) NSMutableSet<NSString *> *expanded;
@property (nonatomic, strong) UIButton *countryButton;
@property (nonatomic, strong) UIButton *starButton;
@property (nonatomic, strong) UISegmentedControl *sortControl;
@end

@implementation BSReviewsViewController

- (instancetype)initWithApp:(NSDictionary *)app
{
	if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {
		_app = [app copy];
		_country = [[BSStore storeCountry] lowercaseString] ?: @"us";
		_reviews = [NSMutableArray array];
		_expanded = [NSMutableSet set];
	}
	return self;
}

- (long long)appId { return [self.app[@"appId"] longLongValue]; }

- (void)viewDidLoad
{
	[super viewDidLoad];
	self.title = BSL(@"Ratings & Reviews");
	self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
	[self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"Cell"];
	self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"square.and.pencil"] style:UIBarButtonItemStylePlain target:self action:@selector(writeReview)];

	// Başlık: ülke, yıldız filtresi, sıralama
	self.countryButton = [self menuButton];
	self.starButton = [self menuButton];
	self.sortControl = [[UISegmentedControl alloc] initWithItems:@[BSL(@"Most Recent"), BSL(@"Most Helpful")]];
	self.sortControl.selectedSegmentIndex = 0;
	[self.sortControl addTarget:self action:@selector(sortChanged) forControlEvents:UIControlEventValueChanged];
	UIStackView *buttons = [[UIStackView alloc] initWithArrangedSubviews:@[self.countryButton, self.starButton]];
	buttons.spacing = 8;
	buttons.distribution = UIStackViewDistributionFillEqually;
	UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[buttons, self.sortControl]];
	stack.axis = UILayoutConstraintAxisVertical;
	stack.spacing = 10;
	stack.translatesAutoresizingMaskIntoConstraints = NO;
	UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 96)];
	header.preservesSuperviewLayoutMargins = YES;
	[header addSubview:stack];
	[NSLayoutConstraint activateConstraints:@[
		[stack.leadingAnchor constraintEqualToAnchor:header.layoutMarginsGuide.leadingAnchor],
		[stack.trailingAnchor constraintEqualToAnchor:header.layoutMarginsGuide.trailingAnchor],
		[stack.centerYAnchor constraintEqualToAnchor:header.centerYAnchor],
		[self.countryButton.heightAnchor constraintEqualToConstant:36],
	]];
	self.tableView.tableHeaderView = header;
	[self updateMenus];

	self.refreshControl = [UIRefreshControl new];
	[self.refreshControl addTarget:self action:@selector(reload) forControlEvents:UIControlEventValueChanged];
	[self reload];
}

- (UIButton *)menuButton
{
	UIButtonConfiguration *config = [UIButtonConfiguration tintedButtonConfiguration];
	config.cornerStyle = UIButtonConfigurationCornerStyleMedium;
	config.titleLineBreakMode = NSLineBreakByTruncatingTail;
	config.image = [UIImage systemImageNamed:@"chevron.up.chevron.down" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:11 weight:UIImageSymbolWeightSemibold]];
	config.imagePlacement = NSDirectionalRectEdgeTrailing;
	config.imagePadding = 6;
	UIButton *button = [UIButton buttonWithConfiguration:config primaryAction:nil];
	button.showsMenuAsPrimaryAction = YES;
	return button;
}

- (NSString *)countryName:(NSString *)code
{
	NSLocale *locale = [NSLocale localeWithLocaleIdentifier:[BSLocalization currentLanguage]];
	return [locale displayNameForKey:NSLocaleCountryCode value:code.uppercaseString] ?: code.uppercaseString;
}

- (void)updateMenus
{
	__weak typeof(self) weakSelf = self;
	// Ülke: seçilebilir ülkeler + cihazın ülkesi
	NSMutableOrderedSet *codes = [NSMutableOrderedSet orderedSetWithArray:[BSStore selectableStoreCountries]];
	[codes addObject:self.country];
	NSMutableArray *countries = [NSMutableArray array];
	for (NSString *code in codes) {
		UIAction *a = [UIAction actionWithTitle:[NSString stringWithFormat:@"%@ (%@)", [self countryName:code], code.uppercaseString] image:nil identifier:nil handler:^(UIAction *action) {
			weakSelf.country = code;
			[weakSelf updateMenus];
			[weakSelf reload];
		}];
		a.state = [code isEqualToString:self.country] ? UIMenuElementStateOn : UIMenuElementStateOff;
		[countries addObject:a];
	}
	[countries sortUsingComparator:^NSComparisonResult(UIAction *x, UIAction *y) { return [x.title localizedCaseInsensitiveCompare:y.title]; }];
	self.countryButton.menu = [UIMenu menuWithTitle:BSL(@"Show reviews from") children:countries];
	[self.countryButton setTitle:[NSString stringWithFormat:@"%@ (%@)", [self countryName:self.country], self.country.uppercaseString] forState:UIControlStateNormal];

	// Yıldız
	NSMutableArray *stars = [NSMutableArray arrayWithObject:[UIAction actionWithTitle:BSL(@"All ratings") image:nil identifier:nil handler:^(UIAction *a) { weakSelf.starFilter = 0; [weakSelf updateMenus]; [weakSelf applyFilter]; }]];
	for (NSInteger n = 5; n >= 1; n--) {
		[stars addObject:[UIAction actionWithTitle:[BSReviews starsForRating:n] image:nil identifier:nil handler:^(UIAction *a) { weakSelf.starFilter = n; [weakSelf updateMenus]; [weakSelf applyFilter]; }]];
	}
	for (NSUInteger i = 0; i < stars.count; i++) ((UIAction *)stars[i]).state = (NSInteger)(i == 0 ? 0 : 6 - i) == self.starFilter ? UIMenuElementStateOn : UIMenuElementStateOff;
	self.starButton.menu = [UIMenu menuWithTitle:BSL(@"Filter by rating") children:stars];
	[self.starButton setTitle:self.starFilter ? [BSReviews starsForRating:self.starFilter] : BSL(@"All ratings") forState:UIControlStateNormal];
}

#pragma mark - Yükleme

- (void)sortChanged
{
	self.sort = self.sortControl.selectedSegmentIndex == 1 ? BSReviewSortHelpful : BSReviewSortRecent;
	[self reload];
}

- (void)reload
{
	self.generation++;
	[self.reviews removeAllObjects];
	[self.expanded removeAllObjects];
	self.loadedPages = 0;
	self.finished = NO;
	self.loading = NO;
	self.problem = nil;
	self.countryApp = nil;
	self.countryChecked = NO;
	[self applyFilter];
	[self loadNextPage];

	// Bu ülkedeki puan özeti
	NSUInteger generation = self.generation;
	NSString *country = self.country;
	__weak typeof(self) weakSelf = self;
	[BSStore lookupAppsForAppIds:@[@(self.appId)] country:country checkedCompletion:^(NSDictionary<NSNumber *, NSDictionary *> *apps, NSSet<NSNumber *> *checked) {
		if (weakSelf.generation != generation) return;
		weakSelf.countryApp = apps[@(weakSelf.appId)];
		weakSelf.countryChecked = [checked containsObject:@(weakSelf.appId)];
		[weakSelf.tableView reloadSections:[NSIndexSet indexSetWithIndex:BSReviewsSectionSummary] withRowAnimation:UITableViewRowAnimationNone];
	}];
}

- (void)loadNextPage
{
	if (self.loading || self.finished || self.appId <= 0) return;
	if (self.loadedPages >= [BSReviews maxPages]) { self.finished = YES; return; }
	self.loading = YES;
	NSUInteger generation = self.generation;
	NSUInteger page = self.loadedPages + 1;
	__weak typeof(self) weakSelf = self;
	[BSReviews fetchReviewsForAppId:self.appId country:self.country sort:self.sort page:page completion:^(NSArray<NSDictionary *> *reviews, NSString *errorMessage) {
		typeof(self) strongSelf = weakSelf;
		if (!strongSelf || strongSelf.generation != generation) return;
		strongSelf.loading = NO;
		[strongSelf.refreshControl endRefreshing];
		if (!reviews) { strongSelf.problem = errorMessage; strongSelf.finished = YES; [strongSelf applyFilter]; return; }
		strongSelf.loadedPages = page;
		// Aynı yorum iki sayfada gelebilir
		NSMutableSet *known = [NSMutableSet set];
		for (NSDictionary *r in strongSelf.reviews) [known addObject:r[@"id"]];
		NSUInteger added = 0;
		for (NSDictionary *r in reviews) if (![known containsObject:r[@"id"]]) { [strongSelf.reviews addObject:r]; added++; }
		if (!added || reviews.count < 50 || page >= [BSReviews maxPages]) strongSelf.finished = YES;
		[strongSelf applyFilter];
		// Yıldız filtresiyle ekran dolmadıysa bir sonraki sayfa da alınır
		if (!strongSelf.finished && strongSelf.visible.count < 10) [strongSelf loadNextPage];
	}];
}

- (void)applyFilter
{
	NSMutableArray *list = [NSMutableArray array];
	for (NSDictionary *r in self.reviews) if (!self.starFilter || [r[@"rating"] integerValue] == self.starFilter) [list addObject:r];
	self.visible = list;
	[self.tableView reloadData];
	if (self.starFilter && !self.finished && !self.loading && list.count < 10) [self loadNextPage];
}

- (void)writeReview
{
	[BSWriteReviewViewController presentForApp:self.app from:self];
}

#pragma mark - Tablo

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
	if (section == BSReviewsSectionSummary) return 2;
	return self.visible.count + ((self.loading || !self.visible.count || !self.finished) ? 1 : 0);
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
	if (section == BSReviewsSectionSummary) return nil;
	if (!self.visible.count) return BSL(@"Reviews");
	return BSLF(@"%lu reviews", (unsigned long)self.visible.count);
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
	if (section == BSReviewsSectionSummary)
		return BSL(@"Reviews are sent from BaklavaStore with the Apple ID on this device and appear in that account's country. A star rating can be given without writing a review.");
	return BSL(@"From Apple's customer reviews feed. Apple gives at most the latest 500 reviews per country.");
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
	UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Cell" forIndexPath:indexPath];
	cell.accessoryType = UITableViewCellAccessoryNone;
	cell.selectionStyle = UITableViewCellSelectionStyleDefault;
	UIListContentConfiguration *content = [UIListContentConfiguration subtitleCellConfiguration];
	content.secondaryTextProperties.color = [UIColor secondaryLabelColor];

	if (indexPath.section == BSReviewsSectionSummary) {
		if (indexPath.row == 0) {
			cell.selectionStyle = UITableViewCellSelectionStyleNone;
			NSDictionary *app = self.countryApp;
			long long count = [app[@"ratingCount"] longLongValue];
			NSString *where = [self countryName:self.country];
			if (count > 0) {
				double rating = [app[@"rating"] doubleValue];
				content.text = [NSString stringWithFormat:@"%.1f  %@", rating, [BSReviews starsForRating:rating]];
				content.textProperties.font = [UIFont systemFontOfSize:22 weight:UIFontWeightBold];
				content.secondaryText = BSLF(@"%lld ratings in %@", count, where);
			} else if (self.countryChecked && !app) {
				content.text = BSL(@"Not on this App Store");
				content.secondaryText = BSLF(@"The app isn't sold in %@, so there are no ratings there.", where);
			} else if (app) {
				content.text = BSL(@"No ratings yet");
				content.secondaryText = where;
			} else {
				content.text = BSL(@"Loading ratings…");
				content.secondaryText = where;
			}
		} else {
			content.text = BSL(@"Write a Review");
			content.secondaryText = BSL(@"Give stars and write a review here");
			content.textProperties.color = self.view.tintColor;
			content.image = [UIImage systemImageNamed:@"square.and.pencil"];
		}
		cell.contentConfiguration = content;
		return cell;
	}

	if (indexPath.row >= (NSInteger)self.visible.count) {
		cell.selectionStyle = UITableViewCellSelectionStyleNone;
		if (self.loading || !self.finished) content.text = BSL(@"Loading reviews…");
		else if (self.problem) content.text = self.problem;
		else content.text = self.starFilter ? BSL(@"No reviews with this rating.") : BSLF(@"No reviews in %@ yet.", [self countryName:self.country]);
		content.textProperties.color = [UIColor secondaryLabelColor];
		cell.contentConfiguration = content;
		if (!self.finished) dispatch_async(dispatch_get_main_queue(), ^{ [self loadNextPage]; });
		return cell;
	}

	NSDictionary *r = self.visible[indexPath.row];
	NSMutableArray *meta = [NSMutableArray arrayWithObject:[BSReviews starsForRating:[r[@"rating"] doubleValue]]];
	if ([r[@"author"] length]) [meta addObject:r[@"author"]];
	if (r[@"date"]) [meta addObject:BSLocalDateText(r[@"date"], NO)];
	if (r[@"version"]) [meta addObject:BSLF(@"Version %@", r[@"version"])];
	if ([r[@"voteCount"] integerValue] > 0) [meta addObject:BSLF(@"%ld of %ld found it helpful", (long)[r[@"voteSum"] integerValue], (long)[r[@"voteCount"] integerValue])];
	content.text = [r[@"title"] length] ? r[@"title"] : BSL(@"(no title)");
	content.textProperties.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
	content.secondaryText = [NSString stringWithFormat:@"%@\n\n%@", [meta componentsJoinedByString:@" · "], r[@"body"]];
	BOOL expanded = [self.expanded containsObject:r[@"id"]];
	content.secondaryTextProperties.numberOfLines = expanded ? 0 : 7;
	content.secondaryTextProperties.color = [UIColor labelColor];
	content.textToSecondaryTextVerticalPadding = 6;
	cell.contentConfiguration = content;
	return cell;
}

- (void)tableView:(UITableView *)tableView willDisplayCell:(UITableViewCell *)cell forRowAtIndexPath:(NSIndexPath *)indexPath
{
	if (indexPath.section == BSReviewsSectionList && indexPath.row + 5 >= (NSInteger)self.visible.count) [self loadNextPage];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
	[tableView deselectRowAtIndexPath:indexPath animated:YES];
	if (indexPath.section == BSReviewsSectionSummary) { if (indexPath.row == 1) [self writeReview]; return; }
	if (indexPath.row >= (NSInteger)self.visible.count) return;
	NSString *rid = self.visible[indexPath.row][@"id"];
	if ([self.expanded containsObject:rid]) [self.expanded removeObject:rid]; else [self.expanded addObject:rid];
	[tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationAutomatic];
}

- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath point:(CGPoint)point
{
	if (indexPath.section != BSReviewsSectionList || indexPath.row >= (NSInteger)self.visible.count) return nil;
	NSDictionary *r = self.visible[indexPath.row];
	return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggested) {
		UIAction *copy = [UIAction actionWithTitle:BSL(@"Copy review") image:[UIImage systemImageNamed:@"doc.on.doc"] identifier:nil handler:^(UIAction *a) {
			[UIPasteboard generalPasteboard].string = [NSString stringWithFormat:@"%@ %@\n%@", [BSReviews starsForRating:[r[@"rating"] doubleValue]], r[@"title"], r[@"body"]];
		}];
		return [UIMenu menuWithTitle:@"" children:@[copy]];
	}];
}

@end
