#import "BSScreenshotStrip.h"
#import "BSIconLoader.h"

static const CGFloat kBSStripHeight = 300;
static const CGFloat kBSStripSpacing = 10;

@interface BSScreenshotStrip ()
@property (nonatomic, strong) UISegmentedControl *picker;
@property (nonatomic, strong) UIScrollView *scroll;
@property (nonatomic, strong) UIStackView *stack;
@property (nonatomic, strong) NSLayoutConstraint *scrollTop;
@property (nonatomic, copy) NSArray<NSString *> *phone;
@property (nonatomic, copy) NSArray<NSString *> *pad;
@property (nonatomic, copy) NSArray<NSString *> *shown;
@end

@implementation BSScreenshotStrip

- (instancetype)initWithFrame:(CGRect)frame
{
	if ((self = [super initWithFrame:frame])) {
		_picker = [[UISegmentedControl alloc] initWithItems:@[@"iPhone", @"iPad"]];
		_picker.translatesAutoresizingMaskIntoConstraints = NO;
		[_picker addTarget:self action:@selector(pickerChanged) forControlEvents:UIControlEventValueChanged];
		[self addSubview:_picker];

		_scroll = [UIScrollView new];
		_scroll.translatesAutoresizingMaskIntoConstraints = NO;
		_scroll.showsHorizontalScrollIndicator = NO;
		_scroll.alwaysBounceHorizontal = YES;
		[self addSubview:_scroll];

		_stack = [UIStackView new];
		_stack.translatesAutoresizingMaskIntoConstraints = NO;
		_stack.axis = UILayoutConstraintAxisHorizontal;
		_stack.spacing = kBSStripSpacing;
		_stack.alignment = UIStackViewAlignmentCenter;
		[_scroll addSubview:_stack];

		_scrollTop = [_scroll.topAnchor constraintEqualToAnchor:self.topAnchor constant:44];
		[NSLayoutConstraint activateConstraints:@[
			[_picker.topAnchor constraintEqualToAnchor:self.topAnchor],
			[_picker.centerXAnchor constraintEqualToAnchor:self.centerXAnchor],
			[_picker.widthAnchor constraintEqualToConstant:220],
			_scrollTop,
			[_scroll.leadingAnchor constraintEqualToAnchor:self.leadingAnchor],
			[_scroll.trailingAnchor constraintEqualToAnchor:self.trailingAnchor],
			[_scroll.bottomAnchor constraintEqualToAnchor:self.bottomAnchor],
			[_scroll.heightAnchor constraintEqualToConstant:kBSStripHeight],
			[_stack.topAnchor constraintEqualToAnchor:_scroll.contentLayoutGuide.topAnchor],
			[_stack.bottomAnchor constraintEqualToAnchor:_scroll.contentLayoutGuide.bottomAnchor],
			[_stack.leadingAnchor constraintEqualToAnchor:_scroll.contentLayoutGuide.leadingAnchor],
			[_stack.trailingAnchor constraintEqualToAnchor:_scroll.contentLayoutGuide.trailingAnchor],
			[_stack.heightAnchor constraintEqualToAnchor:_scroll.frameLayoutGuide.heightAnchor],
		]];
	}
	return self;
}

- (void)setPhoneURLs:(NSArray<NSString *> *)phone padURLs:(NSArray<NSString *> *)pad
{
	if ([phone isEqualToArray:self.phone ?: @[]] && [pad isEqualToArray:self.pad ?: @[]] && self.shown) return;
	self.phone = phone ?: @[];
	self.pad = pad ?: @[];
	BOOL both = self.phone.count && self.pad.count;
	self.picker.hidden = !both;
	self.scrollTop.constant = both ? 44 : 0;
	// Bu cihaz iPad ise önce iPad görüntüleri
	BOOL padFirst = UIDevice.currentDevice.userInterfaceIdiom == UIUserInterfaceIdiomPad;
	self.picker.selectedSegmentIndex = (both && padFirst) || !self.phone.count ? 1 : 0;
	[self show:self.picker.selectedSegmentIndex == 1 ? self.pad : self.phone];
}

- (void)pickerChanged
{
	[self show:self.picker.selectedSegmentIndex == 1 ? self.pad : self.phone];
	[self.scroll setContentOffset:CGPointZero animated:NO];
}

- (void)show:(NSArray<NSString *> *)urls
{
	self.shown = urls;
	for (UIView *v in self.stack.arrangedSubviews) { [self.stack removeArrangedSubview:v]; [v removeFromSuperview]; }
	BOOL pad = urls == self.pad;
	[urls enumerateObjectsUsingBlock:^(NSString *url, NSUInteger i, BOOL *stop) {
		UIImageView *view = [UIImageView new];
		view.translatesAutoresizingMaskIntoConstraints = NO;
		view.contentMode = UIViewContentModeScaleAspectFill;
		view.clipsToBounds = YES;
		view.layer.cornerRadius = 14;
		view.layer.cornerCurve = kCACornerCurveContinuous;
		view.layer.borderWidth = 0.5;
		view.layer.borderColor = [UIColor separatorColor].CGColor;
		view.backgroundColor = [UIColor tertiarySystemFillColor];
		view.userInteractionEnabled = YES;
		view.tag = (NSInteger)i;
		[view addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(tapped:)]];
		// Yüklenene kadar tahmini oran: iPhone dikey, iPad yatay olabilir; gelince gerçek orana geçilir
		CGFloat ratio = pad ? 0.75 : 0.46;
		NSLayoutConstraint *width = [view.widthAnchor constraintEqualToAnchor:view.heightAnchor multiplier:ratio];
		[NSLayoutConstraint activateConstraints:@[[view.heightAnchor constraintEqualToConstant:kBSStripHeight], width]];
		[self.stack addArrangedSubview:view];
		__weak UIImageView *weakView = view;
		__block NSLayoutConstraint *widthRef = width;
		BSLoadRemoteIcon(url, ^(UIImage *image) {
			UIImageView *v = weakView;
			if (!v || !image || image.size.height <= 0) return;
			v.image = image;
			widthRef.active = NO;
			widthRef = [v.widthAnchor constraintEqualToAnchor:v.heightAnchor multiplier:image.size.width / image.size.height];
			widthRef.active = YES;
		});
	}];
	self.stack.layoutMargins = UIEdgeInsetsMake(0, 16, 0, 16);
	self.stack.layoutMarginsRelativeArrangement = YES;
}

- (void)tapped:(UITapGestureRecognizer *)gesture
{
	if (self.onTap && self.shown.count) self.onTap(self.shown, (NSUInteger)gesture.view.tag);
}

@end

#pragma mark - Tam ekran

@interface BSScreenshotViewer () <UIScrollViewDelegate>
@property (nonatomic, copy) NSArray<NSString *> *urls;
@property (nonatomic, assign) NSUInteger startIndex;
@property (nonatomic, strong) UIScrollView *pager;
@property (nonatomic, strong) NSMutableArray<UIImageView *> *views;
@property (nonatomic, strong) UILabel *counter;
@property (nonatomic, assign) BOOL didScrollToStart;
@end

@implementation BSScreenshotViewer

- (instancetype)initWithURLs:(NSArray<NSString *> *)urls index:(NSUInteger)index
{
	if ((self = [super initWithNibName:nil bundle:nil])) {
		_urls = [urls copy];
		_startIndex = MIN(index, urls.count ? urls.count - 1 : 0);
		self.modalPresentationStyle = UIModalPresentationFullScreen;
		self.modalTransitionStyle = UIModalTransitionStyleCrossDissolve;
	}
	return self;
}

- (void)viewDidLoad
{
	[super viewDidLoad];
	self.view.backgroundColor = [UIColor blackColor];
	self.pager = [[UIScrollView alloc] initWithFrame:self.view.bounds];
	self.pager.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
	self.pager.pagingEnabled = YES;
	self.pager.showsHorizontalScrollIndicator = NO;
	self.pager.delegate = self;
	self.pager.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
	[self.view addSubview:self.pager];

	self.views = [NSMutableArray array];
	for (NSString *url in self.urls) {
		UIImageView *v = [UIImageView new];
		v.contentMode = UIViewContentModeScaleAspectFit;
		[self.pager addSubview:v];
		[self.views addObject:v];
		__weak UIImageView *weakView = v;
		BSLoadRemoteIcon(url, ^(UIImage *image) { weakView.image = image; });
	}

	self.counter = [UILabel new];
	self.counter.translatesAutoresizingMaskIntoConstraints = NO;
	self.counter.textColor = [UIColor colorWithWhite:1 alpha:0.8];
	self.counter.font = [UIFont monospacedDigitSystemFontOfSize:15 weight:UIFontWeightSemibold];
	[self.view addSubview:self.counter];

	UIButton *close = [UIButton systemButtonWithImage:[UIImage systemImageNamed:@"xmark.circle.fill"] target:self action:@selector(close)];
	close.translatesAutoresizingMaskIntoConstraints = NO;
	close.tintColor = [UIColor colorWithWhite:1 alpha:0.85];
	[close setPreferredSymbolConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:28] forImageInState:UIControlStateNormal];
	[self.view addSubview:close];
	[NSLayoutConstraint activateConstraints:@[
		[close.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:8],
		[close.trailingAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.trailingAnchor constant:-12],
		[self.counter.centerXAnchor constraintEqualToAnchor:self.view.centerXAnchor],
		[self.counter.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor constant:-8],
	]];
	[self.pager addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(close)]];
	[self updateCounter];
}

- (void)viewDidLayoutSubviews
{
	[super viewDidLayoutSubviews];
	CGSize size = self.pager.bounds.size;
	UIEdgeInsets safe = self.view.safeAreaInsets;
	[self.views enumerateObjectsUsingBlock:^(UIImageView *v, NSUInteger i, BOOL *stop) {
		v.frame = CGRectMake(i * size.width + 12, safe.top + 48, size.width - 24, size.height - safe.top - safe.bottom - 88);
	}];
	NSUInteger page = self.didScrollToStart ? [self currentPage] : self.startIndex;
	self.pager.contentSize = CGSizeMake(size.width * self.views.count, size.height);
	self.pager.contentOffset = CGPointMake(page * size.width, 0);
	self.didScrollToStart = YES;
	[self updateCounter];
}

- (NSUInteger)currentPage
{
	CGFloat w = self.pager.bounds.size.width;
	if (w <= 0) return 0;
	return (NSUInteger)MAX(0, MIN((NSInteger)self.views.count - 1, (NSInteger)lround(self.pager.contentOffset.x / w)));
}

- (void)updateCounter
{
	self.counter.text = self.urls.count > 1 ? [NSString stringWithFormat:@"%lu / %lu", (unsigned long)[self currentPage] + 1, (unsigned long)self.urls.count] : nil;
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView { [self updateCounter]; }
- (void)close { [self dismissViewControllerAnimated:YES completion:nil]; }
- (BOOL)prefersStatusBarHidden { return YES; }

@end
