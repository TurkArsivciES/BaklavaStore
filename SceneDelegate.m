#import "SceneDelegate.h"
#import "BSRootViewController.h"

@implementation SceneDelegate

- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)connectionOptions {
	if(![scene isKindOfClass:[UIWindowScene class]]) return;

	UIWindowScene *windowScene = (UIWindowScene *)scene;
	self.window = [[UIWindow alloc] initWithWindowScene:windowScene];

	BSRootViewController *root = [[BSRootViewController alloc] init];
	UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:root];
	nav.navigationBar.prefersLargeTitles = YES;

	self.window.rootViewController = nav;
	[self.window makeKeyAndVisible];
}

@end
