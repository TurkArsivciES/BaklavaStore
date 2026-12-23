#import "SceneDelegate.h"
#import "BSTabBarController.h"
#import "BSLocalization.h"

@implementation SceneDelegate

- (UIViewController *)makeRoot
{
	return [[BSTabBarController alloc] init];
}

- (void)scene:(UIScene *)scene willConnectToSession:(UISceneSession *)session options:(UISceneConnectionOptions *)connectionOptions {
	if(![scene isKindOfClass:[UIWindowScene class]]) return;

	UIWindowScene *windowScene = (UIWindowScene *)scene;
	self.window = [[UIWindow alloc] initWithWindowScene:windowScene];
	self.window.rootViewController = [self makeRoot];
	[self.window makeKeyAndVisible];

	// Dil değişince arayüzü yeni dille baştan kur
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(languageChanged) name:BSLanguageDidChangeNotification object:nil];
}

- (void)languageChanged
{
	UIWindow *window = self.window;
	UIViewController *root = [self makeRoot];
	[UIView transitionWithView:window duration:0.3 options:UIViewAnimationOptionTransitionCrossDissolve animations:^{
		window.rootViewController = root;
	} completion:nil];
}

@end
