#import "BSFavoriteVersionsViewController.h"
#import "BSFavorites.h"
#import "BSStore.h"
#import "BSInstallWatcher.h"
#import "BSIconLoader.h"
#import "BSLocalization.h"
#import "UIViewController+BSAlerts.h"
#import "BSDownloadLink.h"

static NSString *BSText(id value)
{
	return value ? [NSString stringWithFormat:@"%@", value] : nil;
}

static long long BSLong(id value)
{
	return [value respondsToSelector:@selector(longLongValue)] ? [value longLongValue] : 0;
}

@interface BSFavoriteVersionsViewController ()
// Her grup: @{appId, name, bundleId, artworkURL, versions: [...]}
@property (nonatomic, copy) NSArray<NSDictionary *> *groups;
@end

@implementation BSFavoriteVersionsViewController

- (instancetype)init
{
	return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad
{
	[super viewDidLoad];
	self.title = BSL(@"Favorite Versions");
	[self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"Cell"];
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reload) name:BSFavoritesDidChangeNotification object:nil];
	[self reload];
}

- (void)dealloc
{
	[[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)reload
{
	NSMutableArray *groups = [NSMutableArray array];
	NSMutableDictionary *byApp = [NSMutableDictionary dictionary];
	for (NSDictionary *v in [BSFavorites favoriteVersions]) {
		NSNumber *appId = @(BSLong(v[@"appId"]));
		NSMutableDictionary *group = byApp[appId];
		if (!group) {
			group = [NSMutableDictionary dictionary];
			group[@"appId"] = appId;
			group[@"versions"] = [NSMutableArray array];
			byApp[appId] = group;
			[groups addObject:group];
		}
		// Uygulama bilgisi ilk dolu kayıttan alınır.
		for (NSString *key in @[@"name", @"bundleId", @"artworkURL"])
			if (!group[key] && [v[key] isKindOfClass:[NSString class]]) group[key] = v[key];
		[group[@"versions"] addObject:v];
	}
	self.groups = groups;
	[self.tableView reloadData];
}

#pragma mark - Tablo

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
	return MAX((NSInteger)self.groups.count, 1);
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
	if (self.groups.count == 0) return 0;
	return [self.groups[section][@"versions"] count];
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
	if (self.groups.count == 0) return nil;
	NSDictionary *g = self.groups[section];
	return g[@"name"] ?: [NSString stringWithFormat:@"ID %@", g[@"appId"]];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
	if (self.groups.count == 0)
		return BSL(@"No favorite versions yet. In the version list, swipe right on a version to add it here.");
	if (section == (NSInteger)self.groups.count - 1)
		return BSL(@"Tap a version to download it. Swipe left to remove it from your favorites.");
	return nil;
}

- (NSDictionary *)versionAtIndexPath:(NSIndexPath *)indexPath
{
	return self.groups[indexPath.section][@"versions"][indexPath.row];
}

- (UIImage *)iconForGroup:(NSDictionary *)group indexPath:(NSIndexPath *)indexPath
{
	UIImage *icon = BSInstalledAppIcon(group[@"bundleId"]);
	if (icon) return icon;
	NSString *url = group[@"artworkURL"];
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
	NSDictionary *group = self.groups[indexPath.section];
	NSDictionary *v = [self versionAtIndexPath:indexPath];

	UIListContentConfiguration *content = [UIListContentConfiguration subtitleCellConfiguration];
	content.text = BSText(v[@"version"]) ?: @"?";
	content.textProperties.font = [UIFont monospacedDigitSystemFontOfSize:16 weight:UIFontWeightMedium];
	content.secondaryText = [NSString stringWithFormat:@"ID: %@", v[@"versionId"] ?: @"?"];
	content.secondaryTextProperties.color = [UIColor secondaryLabelColor];
	content.image = [self iconForGroup:group indexPath:indexPath];
	content.imageProperties.maximumSize = CGSizeMake(36, 36);
	content.imageProperties.reservedLayoutSize = CGSizeMake(36, 36);
	content.imageProperties.cornerRadius = 8;
	cell.contentConfiguration = content;
	cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
	return cell;
}

- (UISwipeActionsConfiguration *)tableView:(UITableView *)tableView trailingSwipeActionsConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath
{
	NSDictionary *v = [self versionAtIndexPath:indexPath];
	UIContextualAction *remove = [UIContextualAction contextualActionWithStyle:UIContextualActionStyleDestructive title:BSL(@"Remove") handler:^(UIContextualAction *a, UIView *view, void (^done)(BOOL)) {
		[BSFavorites removeFavoriteVersion:BSLong(v[@"versionId"]) appId:BSLong(v[@"appId"])];
		done(YES);
	}];
	remove.image = [UIImage systemImageNamed:@"star.slash"];
	return [UISwipeActionsConfiguration configurationWithActions:@[remove]];
}

- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath point:(CGPoint)point
{
	NSDictionary *v = [self versionAtIndexPath:indexPath];
	return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggested) {
		UIAction *copy = [UIAction actionWithTitle:BSL(@"Copy version ID") image:[UIImage systemImageNamed:@"doc.on.doc"] identifier:nil handler:^(UIAction *a) {
			[UIPasteboard generalPasteboard].string = BSText(v[@"versionId"]) ?: @"";
		}];
		UIAction *link = [UIAction actionWithTitle:BSL(@"Copy download link") image:[UIImage systemImageNamed:@"link"] identifier:nil handler:^(UIAction *a) {
			[self bs_copyDownloadLinkForAppId:BSLong(v[@"appId"]) versionId:BSLong(v[@"versionId"])];
		}];
		UIAction *remove = [UIAction actionWithTitle:BSL(@"Remove from Favorites") image:[UIImage systemImageNamed:@"star.slash"] identifier:nil handler:^(UIAction *a) {
			[BSFavorites removeFavoriteVersion:BSLong(v[@"versionId"]) appId:BSLong(v[@"appId"])];
		}];
		remove.attributes = UIMenuElementAttributesDestructive;
		return [UIMenu menuWithTitle:@"" children:@[copy, link, remove]];
	}];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
	[tableView deselectRowAtIndexPath:indexPath animated:YES];
	NSDictionary *group = self.groups[indexPath.section];
	NSDictionary *v = [self versionAtIndexPath:indexPath];
	long long appId = BSLong(v[@"appId"]);
	long long versionId = BSLong(v[@"versionId"]);
	NSString *label = [NSString stringWithFormat:@"%@ %@", group[@"name"] ?: @"", BSText(v[@"version"]) ?: @""];
	label = [label stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];

	NSString *msg = BSLF(@"%@ will be downloaded again from the App Store with your account. If the app is installed, you may need to delete it first.", label);
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:BSL(@"Download from the App Store?") message:msg preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
	[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Download") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		[self bs_showProgress:BSL(@"Sending request…")];
		[BSStore downloadAppId:appId versionId:versionId completion:^(NSString *errorMessage) {
			[self bs_hideProgressThen:^{
				if (errorMessage) [self bs_showAlert:BSL(@"Download failed") message:errorMessage];
				else [BSInstallWatcher watchAppId:appId bundleId:group[@"bundleId"] name:group[@"name"] artworkURL:group[@"artworkURL"] label:BSText(v[@"version"])];
			}];
		}];
	}]];
	[self presentViewController:alert animated:YES completion:nil];
}

@end
