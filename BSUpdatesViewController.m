#import "BSUpdatesViewController.h"
#import "BSUpdates.h"
#import "BSIconLoader.h"
#import "BSLocalization.h"

@interface BSUpdatesViewController ()
@property (nonatomic, copy) NSArray<NSDictionary *> *apps;
@property (nonatomic, copy) NSArray<NSDictionary *> *updates;   // yoksayılmayanlar
@property (nonatomic, copy) NSArray<NSDictionary *> *ignored;   // yoksayılanlar
@property (nonatomic, copy) NSString *errorMessage;
@property (nonatomic, assign) BOOL loading;
@property (nonatomic, strong) NSMutableSet<NSString *> *expanded;   // notu açılmış uygulamalar (bundleId)
@end

@implementation BSUpdatesViewController

- (instancetype)initWithApps:(NSArray<NSDictionary *> *)apps
{
	if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) _apps = [apps copy];
	return self;
}

- (void)viewDidLoad
{
	[super viewDidLoad];
	self.title = BSL(@"Updates");
	[self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"Cell"];
	self.refreshControl = [UIRefreshControl new];
	[self.refreshControl addTarget:self action:@selector(reload) forControlEvents:UIControlEventValueChanged];
	[self reload];
}

- (void)reload
{
	self.loading = YES;
	self.errorMessage = nil;
	[self.tableView reloadData];
	__weak typeof(self) weakSelf = self;
	if (self.appsProvider) self.apps = self.appsProvider() ?: @[];
	[BSUpdates checkApps:self.apps completion:^(NSArray<NSDictionary *> *all, NSString *errorMessage) {
		BSUpdatesViewController *me = weakSelf;
		if (!me) return;
		me.loading = NO;
		me.errorMessage = errorMessage;
		me.updates = [all filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"ignored == NO"]];
		me.ignored = [all filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"ignored == YES"]];
		[me.refreshControl endRefreshing];
		[me updateButtons];
		[me.tableView reloadData];
		if (me.onChange) me.onChange();
	}];
}

- (void)updateButtons
{
	if (self.updates.count > 1) {
		__weak typeof(self) weakSelf = self;
		self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithPrimaryAction:[UIAction actionWithTitle:BSL(@"Update all") image:nil identifier:nil handler:^(UIAction *a) {
			BSUpdatesViewController *me = weakSelf;
			if (me.onUpdateAll) me.onUpdateAll(me.updates);
		}]];
	} else {
		self.navigationItem.rightBarButtonItem = nil;
	}
}

#pragma mark - Tablo

- (BOOL)showsStatusRow
{
	return self.loading || (!self.updates.count && !self.ignored.count);
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
	return [self showsStatusRow] ? 1 : 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
	if ([self showsStatusRow]) return 1;
	return section == 0 ? MAX(self.updates.count, (NSUInteger)1) : self.ignored.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
	if ([self showsStatusRow]) return nil;
	if (section == 0) return BSLF(@"Available updates (%lu)", (unsigned long)self.updates.count);
	return self.ignored.count ? BSLF(@"Ignored (%lu)", (unsigned long)self.ignored.count) : nil;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
	if (section != [self numberOfSectionsInTableView:tableView] - 1) return nil;
	return BSL(@"Versions are compared with the App Store (only apps installed from the App Store). Swipe left to ignore an app: it won't be shown as an update and \"Update all\" skips it. BaklavaStore doesn't block updates; to keep an older version, turn off Settings → App Store → App Updates.");
}

- (NSDictionary *)updateAtIndexPath:(NSIndexPath *)indexPath
{
	if ([self showsStatusRow]) return nil;
	NSArray *list = indexPath.section == 0 ? self.updates : self.ignored;
	return indexPath.row < (NSInteger)list.count ? list[indexPath.row] : nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
	UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Cell" forIndexPath:indexPath];
	UIListContentConfiguration *content = [UIListContentConfiguration subtitleCellConfiguration];
	cell.accessoryView = nil;
	cell.selectionStyle = UITableViewCellSelectionStyleDefault;
	NSDictionary *u = [self updateAtIndexPath:indexPath];
	if (!u) {
		cell.selectionStyle = UITableViewCellSelectionStyleNone;
		content.textProperties.color = [UIColor secondaryLabelColor];
		if (self.loading) {
			content.text = BSL(@"Checking for updates…");
			UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
			[spinner startAnimating];
			cell.accessoryView = spinner;
		} else {
			content.text = self.errorMessage ?: BSL(@"All apps are up to date.");
		}
		cell.contentConfiguration = content;
		return cell;
	}
	content.text = u[@"name"];
	// "3.0.6 → 3.1.2 · 21 Kas 2026" ve altında son sürümün yenilikler notu (dokununca tamamı)
	NSMutableString *line = [NSMutableString stringWithFormat:@"%@ → %@", u[@"installed"], u[@"latest"]];
	NSDate *date = [u[@"versionDate"] isKindOfClass:[NSString class]] ? [[NSISO8601DateFormatter new] dateFromString:u[@"versionDate"]] : nil;
	if (date) [line appendFormat:@" · %@", BSDateText(date)];
	NSMutableAttributedString *secondary = [[NSMutableAttributedString alloc] initWithString:line attributes:@{
		NSFontAttributeName: [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline], NSForegroundColorAttributeName: [UIColor secondaryLabelColor]}];
	NSString *notes = [u[@"releaseNotes"] isKindOfClass:[NSString class]] ? [u[@"releaseNotes"] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] : nil;
	BOOL expanded = [self.expanded containsObject:u[@"bundleId"] ?: @""];
	if (notes.length) {
		NSString *shown = notes;
		if (!expanded && (notes.length > 160 || [notes componentsSeparatedByString:@"\n"].count > 3)) {
			NSArray *lines = [notes componentsSeparatedByString:@"\n"];
			shown = [[lines subarrayWithRange:NSMakeRange(0, MIN(lines.count, (NSUInteger)3))] componentsJoinedByString:@"\n"];
			if (shown.length > 160) shown = [shown substringToIndex:160];
			shown = [shown stringByAppendingFormat:@"… %@", BSL(@"more")];
		}
		[secondary appendAttributedString:[[NSAttributedString alloc] initWithString:[@"\n" stringByAppendingString:shown] attributes:@{
			NSFontAttributeName: [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote], NSForegroundColorAttributeName: [UIColor labelColor]}]];
	}
	content.secondaryAttributedText = secondary;
	content.textToSecondaryTextVerticalPadding = 3;
	content.image = BSInstalledAppIcon(u[@"bundleId"]) ?: BSPlaceholderIcon();
	content.imageProperties.maximumSize = CGSizeMake(40, 40);
	content.imageProperties.reservedLayoutSize = CGSizeMake(40, 40);
	content.imageProperties.cornerRadius = 9;
	cell.contentConfiguration = content;

	if (indexPath.section == 0) {
		UIButtonConfiguration *config = [UIButtonConfiguration grayButtonConfiguration];
		config.title = BSL(@"UPDATE");
		config.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
		config.contentInsets = NSDirectionalEdgeInsetsMake(5, 12, 5, 12);
		config.titleTextAttributesTransformer = ^NSDictionary *(NSDictionary *attributes) {
			NSMutableDictionary *a = [attributes mutableCopy];
			a[NSFontAttributeName] = [UIFont systemFontOfSize:14 weight:UIFontWeightBold];
			return a;
		};
		__weak typeof(self) weakSelf = self;
		UIButton *button = [UIButton buttonWithConfiguration:config primaryAction:[UIAction actionWithHandler:^(UIAction *a) {
			BSUpdatesViewController *me = weakSelf;
			if (me.onUpdate) me.onUpdate(u);
		}]];
		[button sizeToFit];
		cell.accessoryView = button;
	}
	return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
	[tableView deselectRowAtIndexPath:indexPath animated:YES];
	NSDictionary *u = [self updateAtIndexPath:indexPath];
	if (!u) return;
	// Dokununca yenilikler notu açılır/kapanır; başka sürüm seçmek basılı tutma menüsünde.
	if (!self.expanded) self.expanded = [NSMutableSet set];
	NSString *key = u[@"bundleId"] ?: @"";
	if ([self.expanded containsObject:key]) [self.expanded removeObject:key]; else [self.expanded addObject:key];
	[tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationAutomatic];
}

- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath point:(CGPoint)point
{
	NSDictionary *u = [self updateAtIndexPath:indexPath];
	if (!u) return nil;
	__weak typeof(self) weakSelf = self;
	return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggested) {
		NSMutableArray *actions = [NSMutableArray array];
		[actions addObject:[UIAction actionWithTitle:BSL(@"Choose another version") image:[UIImage systemImageNamed:@"clock.arrow.circlepath"] identifier:nil handler:^(UIAction *a) {
			BSUpdatesViewController *me = weakSelf;
			if (me.onChooseVersion) me.onChooseVersion(u, [me.tableView cellForRowAtIndexPath:indexPath]);
		}]];
		if ([u[@"releaseNotes"] length]) {
			[actions addObject:[UIAction actionWithTitle:BSL(@"Copy notes") image:[UIImage systemImageNamed:@"doc.on.doc"] identifier:nil handler:^(UIAction *a) {
				[UIPasteboard generalPasteboard].string = u[@"releaseNotes"];
			}]];
		}
		return [UIMenu menuWithTitle:@"" children:actions];
	}];
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath
{
	NSDictionary *u = [self updateAtIndexPath:indexPath];
	if (!u) return nil;
	BOOL ignored = indexPath.section == 1;
	__weak typeof(self) weakSelf = self;
	UIContextualAction *action = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleNormal
	                                                                     title:ignored ? BSL(@"Don't ignore") : BSL(@"Ignore")
	                                                                   handler:^(UIContextualAction *a, UIView *v, void (^done)(BOOL)) {
		[BSUpdates setIgnored:!ignored bundleId:u[@"bundleId"]];
		[weakSelf reload];
		done(YES);
	}];
	action.backgroundColor = ignored ? [UIColor systemBlueColor] : [UIColor systemGrayColor];
	return [UISwipeActionsConfiguration configurationWithActions:@[action]];
}

@end
