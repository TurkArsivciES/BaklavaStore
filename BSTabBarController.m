#import "BSTabBarController.h"
#import "BSRootViewController.h"
#import "BSUpdatesViewController.h"
#import "BSLibraryViewController.h"
#import "BSSettingsViewController.h"
#import "BSUpdates.h"
#import "BSLocalization.h"

@interface BSTabBarController ()
@property (nonatomic, strong) UINavigationController *updatesNav;
@end

@implementation BSTabBarController

static UINavigationController *BSNav(UIViewController *root, NSString *title, NSString *icon, NSString *selectedIcon)
{
	UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:root];
	nav.navigationBar.prefersLargeTitles = YES;
	nav.tabBarItem = [[UITabBarItem alloc] initWithTitle:title image:[UIImage systemImageNamed:icon] selectedImage:[UIImage systemImageNamed:selectedIcon]];
	return nav;
}

- (void)viewDidLoad
{
	[super viewDidLoad];

	BSRootViewController *apps = [[BSRootViewController alloc] init];
	UINavigationController *appsNav = BSNav(apps, BSL(@"Apps"), @"square.grid.2x2", @"square.grid.2x2.fill");

	// Güncellemeler: indirme ve kurulum akışları Uygulamalar ekranındakilerle aynı.
	BSUpdatesViewController *updates = [[BSUpdatesViewController alloc] initWithApps:@[]];
	__weak BSRootViewController *weakApps = apps;
	updates.appsProvider = ^NSArray<NSDictionary *> *{ return weakApps.apps; };
	updates.onUpdate = ^(NSDictionary *u) { [weakApps startDownloadForApp:u versionId:0 label:u[@"latest"]]; };
	updates.onUpdateAll = ^(NSArray<NSDictionary *> *list) { [weakApps updateAll:list]; };
	updates.onChooseVersion = ^(NSDictionary *u, UIView *view) {
		[weakApps lookupAndChooseVersionForApp:@{@"name": u[@"name"] ?: @"", @"bundleId": u[@"bundleId"] ?: @""} fromView:view];
	};
	self.updatesNav = BSNav(updates, BSL(@"Updates"), @"arrow.down.circle", @"arrow.down.circle.fill");

	UINavigationController *libraryNav = BSNav([[BSLibraryViewController alloc] init], BSL(@"Library"), @"books.vertical", @"books.vertical.fill");
	UINavigationController *settingsNav = BSNav([[BSSettingsViewController alloc] init], BSL(@"Settings"), @"gearshape", @"gearshape.fill");

	self.viewControllers = @[appsNav, self.updatesNav, libraryNav, settingsNav];
	// Uygulamalar ekranı hemen yüklensin: kurulu uygulamalar ve güncelleme sayısı açılışta hazır olsun.
	[apps loadViewIfNeeded];

	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(updatesChanged) name:BSUpdatesDidChangeNotification object:nil];
	[self updatesChanged];
}

- (void)dealloc
{
	[[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)updatesChanged
{
	NSInteger count = [BSUpdates lastCount];
	self.updatesNav.tabBarItem.badgeValue = count > 0 ? [NSString stringWithFormat:@"%ld", (long)count] : nil;
}

@end
