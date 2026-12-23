#import "BSActivityBanner.h"

#pragma mark - Dokunuşları geçiren pencere

@interface BSBannerWindow : UIWindow
@end

@implementation BSBannerWindow
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event
{
	UIView *hit = [super hitTest:point withEvent:event];
	// Kartın dışına dokunulursa olay alttaki uygulama penceresine geçer.
	if (hit == self || hit == self.rootViewController.view) return nil;
	return hit;
}
@end

@interface BSBannerRootViewController : UIViewController
@end

@implementation BSBannerRootViewController
// Durum çubuğunu alttaki pencere yönetsin.
- (BOOL)prefersStatusBarHidden { return NO; }
- (UIStatusBarStyle)preferredStatusBarStyle { return UIStatusBarStyleDefault; }
@end

#pragma mark - Kart

@interface BSBannerItemView : UIView
@property (nonatomic, copy) NSString *identifier;
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *titleLabel;
@property (nonatomic, strong) UILabel *detailLabel;
@property (nonatomic, strong) UIProgressView *progressView;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@property (nonatomic, strong) UIButton *closeButton;
@property (nonatomic, copy) void (^cancel)(void);
@property (nonatomic, copy) void (^tap)(void);
@property (nonatomic, assign) BOOL finished;
@end

@implementation BSBannerItemView

- (instancetype)init
{
	if (!(self = [super initWithFrame:CGRectZero])) return nil;

	self.iconView = [UIImageView new];
	self.iconView.contentMode = UIViewContentModeScaleAspectFit;
	self.iconView.layer.cornerRadius = 7;
	self.iconView.layer.masksToBounds = YES;
	self.iconView.translatesAutoresizingMaskIntoConstraints = NO;

	self.titleLabel = [UILabel new];
	self.titleLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightSemibold];
	self.titleLabel.lineBreakMode = NSLineBreakByTruncatingTail;

	self.detailLabel = [UILabel new];
	self.detailLabel.font = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightRegular];
	self.detailLabel.textColor = [UIColor secondaryLabelColor];
	self.detailLabel.numberOfLines = 2;

	self.progressView = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];

	UIStackView *texts = [[UIStackView alloc] initWithArrangedSubviews:@[self.titleLabel, self.detailLabel, self.progressView]];
	texts.axis = UILayoutConstraintAxisVertical;
	texts.spacing = 3;
	texts.translatesAutoresizingMaskIntoConstraints = NO;

	self.spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
	self.spinner.hidesWhenStopped = YES;
	self.spinner.translatesAutoresizingMaskIntoConstraints = NO;

	UIImageSymbolConfiguration *symbol = [UIImageSymbolConfiguration configurationWithPointSize:20];
	self.closeButton = [UIButton buttonWithType:UIButtonTypeSystem];
	[self.closeButton setImage:[UIImage systemImageNamed:@"xmark.circle.fill" withConfiguration:symbol] forState:UIControlStateNormal];
	self.closeButton.tintColor = [UIColor tertiaryLabelColor];
	self.closeButton.translatesAutoresizingMaskIntoConstraints = NO;
	[self.closeButton addTarget:self action:@selector(closeTapped) forControlEvents:UIControlEventTouchUpInside];

	[self addSubview:self.iconView];
	[self addSubview:texts];
	[self addSubview:self.spinner];
	[self addSubview:self.closeButton];
	[NSLayoutConstraint activateConstraints:@[
		[self.iconView.leadingAnchor constraintEqualToAnchor:self.leadingAnchor constant:12],
		[self.iconView.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
		[self.iconView.widthAnchor constraintEqualToConstant:34],
		[self.iconView.heightAnchor constraintEqualToConstant:34],
		[self.spinner.centerXAnchor constraintEqualToAnchor:self.iconView.centerXAnchor],
		[self.spinner.centerYAnchor constraintEqualToAnchor:self.iconView.centerYAnchor],
		[texts.leadingAnchor constraintEqualToAnchor:self.iconView.trailingAnchor constant:10],
		[texts.topAnchor constraintEqualToAnchor:self.topAnchor constant:10],
		[texts.bottomAnchor constraintEqualToAnchor:self.bottomAnchor constant:-10],
		[texts.trailingAnchor constraintEqualToAnchor:self.closeButton.leadingAnchor constant:-6],
		[self.closeButton.trailingAnchor constraintEqualToAnchor:self.trailingAnchor constant:-8],
		[self.closeButton.centerYAnchor constraintEqualToAnchor:self.centerYAnchor],
		[self.closeButton.widthAnchor constraintEqualToConstant:32],
		[self.closeButton.heightAnchor constraintEqualToConstant:32],
	]];
	[self addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped)]];
	return self;
}

- (void)setFraction:(double)fraction
{
	if (self.finished) { self.progressView.hidden = YES; [self.spinner stopAnimating]; return; }
	self.progressView.hidden = fraction < 0;
	if (fraction >= 0) self.progressView.progress = (float)MIN(fraction, 1.0);
	// Simge yokken dönen gösterge simgenin yerinde durur.
	if (!self.iconView.image) [self.spinner startAnimating]; else [self.spinner stopAnimating];
}

- (void)closeTapped
{
	void (^cancel)(void) = self.finished ? nil : self.cancel;
	[BSActivityBanner removeItem:self.identifier];
	if (cancel) cancel();
}

- (void)tapped
{
	if (self.tap) self.tap();
}

@end

#pragma mark - Yönetici

// Yukarı kaydırılıp gizlenen kart bu zamana kadar kendiliğinden geri gelmez.
static NSDate *BSBannerHiddenUntil;

@interface BSActivityBanner ()
@property (nonatomic, strong) BSBannerWindow *window;
@property (nonatomic, strong) UIVisualEffectView *card;
@property (nonatomic, strong) UIStackView *stack;
@property (nonatomic, strong) NSMutableDictionary<NSString *, BSBannerItemView *> *items;
@end

@implementation BSActivityBanner

+ (instancetype)shared
{
	static BSActivityBanner *shared;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ shared = [BSActivityBanner new]; shared.items = [NSMutableDictionary dictionary]; });
	return shared;
}

- (UIWindowScene *)activeScene
{
	for (UIScene *scene in [UIApplication sharedApplication].connectedScenes)
		if ([scene isKindOfClass:[UIWindowScene class]] && scene.activationState == UISceneActivationStateForegroundActive) return (UIWindowScene *)scene;
	for (UIScene *scene in [UIApplication sharedApplication].connectedScenes)
		if ([scene isKindOfClass:[UIWindowScene class]]) return (UIWindowScene *)scene;
	return nil;
}

- (BOOL)ensureWindow
{
	if (self.window) return YES;
	UIWindowScene *scene = [self activeScene];
	if (!scene) return NO;

	self.window = [[BSBannerWindow alloc] initWithWindowScene:scene];
	self.window.windowLevel = UIWindowLevelAlert + 1;   // uyarıların da üstünde
	self.window.backgroundColor = [UIColor clearColor];
	BSBannerRootViewController *root = [BSBannerRootViewController new];
	root.view.backgroundColor = [UIColor clearColor];
	self.window.rootViewController = root;

	self.card = [[UIVisualEffectView alloc] initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemThickMaterial]];
	self.card.layer.cornerRadius = 16;
	self.card.layer.cornerCurve = kCACornerCurveContinuous;
	self.card.clipsToBounds = YES;
	self.card.translatesAutoresizingMaskIntoConstraints = NO;

	self.stack = [UIStackView new];
	self.stack.axis = UILayoutConstraintAxisVertical;
	self.stack.translatesAutoresizingMaskIntoConstraints = NO;
	[self.card.contentView addSubview:self.stack];

	// Gölge kartın arkasında ayrı bir görünümde (kart köşeleri kırptığı için).
	UIView *shadow = [UIView new];
	shadow.translatesAutoresizingMaskIntoConstraints = NO;
	shadow.layer.shadowColor = [UIColor blackColor].CGColor;
	shadow.layer.shadowOpacity = 0.18;
	shadow.layer.shadowRadius = 12;
	shadow.layer.shadowOffset = CGSizeMake(0, 4);
	[shadow addSubview:self.card];
	[root.view addSubview:shadow];

	UILayoutGuide *safe = root.view.safeAreaLayoutGuide;
	[NSLayoutConstraint activateConstraints:@[
		[shadow.topAnchor constraintEqualToAnchor:safe.topAnchor constant:4],
		[shadow.centerXAnchor constraintEqualToAnchor:safe.centerXAnchor],
		[shadow.leadingAnchor constraintGreaterThanOrEqualToAnchor:safe.leadingAnchor constant:10],
		[shadow.trailingAnchor constraintLessThanOrEqualToAnchor:safe.trailingAnchor constant:-10],
		[shadow.widthAnchor constraintLessThanOrEqualToConstant:500],
		[self.card.topAnchor constraintEqualToAnchor:shadow.topAnchor],
		[self.card.bottomAnchor constraintEqualToAnchor:shadow.bottomAnchor],
		[self.card.leadingAnchor constraintEqualToAnchor:shadow.leadingAnchor],
		[self.card.trailingAnchor constraintEqualToAnchor:shadow.trailingAnchor],
		[self.stack.topAnchor constraintEqualToAnchor:self.card.contentView.topAnchor],
		[self.stack.bottomAnchor constraintEqualToAnchor:self.card.contentView.bottomAnchor],
		[self.stack.leadingAnchor constraintEqualToAnchor:self.card.contentView.leadingAnchor],
		[self.stack.trailingAnchor constraintEqualToAnchor:self.card.contentView.trailingAnchor],
	]];
	// Dar ekranlarda kart kenarlara kadar uzasın.
	NSLayoutConstraint *wide = [shadow.widthAnchor constraintEqualToAnchor:safe.widthAnchor constant:-20];
	wide.priority = UILayoutPriorityDefaultHigh;
	wide.active = YES;

	// Yukarı kaydırınca kart gizlenir (işlem sürer, ilerleme bir sonraki güncellemede geri gelir).
	UISwipeGestureRecognizer *swipe = [[UISwipeGestureRecognizer alloc] initWithTarget:self action:@selector(swipedUp)];
	swipe.direction = UISwipeGestureRecognizerDirectionUp;
	[self.card addGestureRecognizer:swipe];

	self.window.hidden = NO;
	return YES;
}

- (void)swipedUp
{
	[UIView animateWithDuration:0.25 animations:^{ self.window.alpha = 0; }];
	BSBannerHiddenUntil = [NSDate dateWithTimeIntervalSinceNow:8];
}

- (void)reveal
{
	if (BSBannerHiddenUntil && [BSBannerHiddenUntil timeIntervalSinceNow] > 0) return;
	BSBannerHiddenUntil = nil;
	if (self.window.alpha < 1) [UIView animateWithDuration:0.25 animations:^{ self.window.alpha = 1; }];
}

- (void)layoutSeparators
{
	NSArray *views = self.stack.arrangedSubviews;
	for (NSUInteger i = 0; i < views.count; i++) {
		UIView *line = [views[i] viewWithTag:77];
		line.hidden = (i == 0);
	}
}

+ (void)showItem:(NSString *)identifier title:(NSString *)title detail:(NSString *)detail fraction:(double)fraction icon:(UIImage *)icon cancel:(void (^)(void))cancel tap:(void (^)(void))tap
{
	BSActivityBanner *banner = [self shared];
	if (![banner ensureWindow]) return;
	BSBannerItemView *item = banner.items[identifier];
	BOOL isNew = (item == nil);
	if (isNew) {
		item = [BSBannerItemView new];
		item.identifier = identifier;
		UIView *line = [UIView new];
		line.tag = 77;
		line.backgroundColor = [UIColor separatorColor];
		line.translatesAutoresizingMaskIntoConstraints = NO;
		[item addSubview:line];
		[NSLayoutConstraint activateConstraints:@[
			[line.topAnchor constraintEqualToAnchor:item.topAnchor],
			[line.leadingAnchor constraintEqualToAnchor:item.leadingAnchor constant:56],
			[line.trailingAnchor constraintEqualToAnchor:item.trailingAnchor],
			[line.heightAnchor constraintEqualToConstant:1.0 / UIScreen.mainScreen.scale],
		]];
		banner.items[identifier] = item;
		item.hidden = YES;
		[banner.stack addArrangedSubview:item];
	}
	item.finished = NO;
	item.titleLabel.text = title;
	item.detailLabel.text = detail;
	item.detailLabel.textColor = [UIColor secondaryLabelColor];
	item.iconView.tintColor = nil;
	if (icon) item.iconView.image = icon;
	item.cancel = cancel;
	item.tap = tap;
	[item setFraction:fraction];
	[banner layoutSeparators];
	if (isNew) {
		BSBannerHiddenUntil = nil;
		[UIView animateWithDuration:0.25 animations:^{ item.hidden = NO; [banner.window layoutIfNeeded]; }];
	}
	[banner reveal];
}

+ (void)updateItem:(NSString *)identifier detail:(NSString *)detail fraction:(double)fraction
{
	BSBannerItemView *item = [self shared].items[identifier];
	if (!item || item.finished) return;
	if (detail) item.detailLabel.text = detail;
	[item setFraction:fraction];
	[[self shared] reveal];
}

+ (void)finishItem:(NSString *)identifier success:(BOOL)success detail:(NSString *)detail removeAfter:(NSTimeInterval)delay tap:(void (^)(void))tap
{
	BSBannerItemView *item = [self shared].items[identifier];
	if (!item) return;
	item.finished = YES;
	item.detailLabel.text = detail;
	item.detailLabel.textColor = success ? [UIColor secondaryLabelColor] : [UIColor systemRedColor];
	if (!item.iconView.image) {
		item.iconView.image = [UIImage systemImageNamed:success ? @"checkmark.circle.fill" : @"exclamationmark.circle.fill"];
		item.iconView.tintColor = success ? [UIColor systemGreenColor] : [UIColor systemRedColor];
	}
	item.tap = tap;
	[item setFraction:-1];
	BSBannerHiddenUntil = nil;
	[[self shared] reveal];
	if (delay > 0) {
		__weak BSBannerItemView *weakItem = item;
		dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
			// Bu arada aynı kimlikle yeni bir işlem başladıysa dokunma.
			if (weakItem && weakItem.finished && [self shared].items[identifier] == weakItem) [self removeItem:identifier];
		});
	}
}

+ (void)removeItem:(NSString *)identifier
{
	BSActivityBanner *banner = [self shared];
	BSBannerItemView *item = banner.items[identifier];
	if (!item) return;
	[banner.items removeObjectForKey:identifier];
	[UIView animateWithDuration:0.25 animations:^{
		item.hidden = YES;
		item.alpha = 0;
		[banner.window layoutIfNeeded];
	} completion:^(BOOL done) {
		[item removeFromSuperview];
		[banner layoutSeparators];
		if (banner.items.count == 0) {
			banner.window.hidden = YES;
			banner.window = nil;
			banner.card = nil;
			banner.stack = nil;
		}
	}];
}

+ (BOOL)hasItem:(NSString *)identifier
{
	return [self shared].items[identifier] != nil;
}

@end
