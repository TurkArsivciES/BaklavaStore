#import "BSWriteReviewViewController.h"
#import "BSReviews.h"
#import "BSLocalization.h"
#import "BSiTunesVersions.h"

@interface BSWriteReviewViewController () <UITextViewDelegate>
@property (nonatomic, copy) NSDictionary *app;
@property (nonatomic, assign) NSInteger rating;
@property (nonatomic, strong) NSArray<UIButton *> *starButtons;
@property (nonatomic, strong) UILabel *ratingLabel;
@property (nonatomic, strong) UITextField *titleField;
@property (nonatomic, strong) UITextView *bodyView;
@property (nonatomic, strong) UILabel *bodyPlaceholder;
@property (nonatomic, strong) UITextField *nicknameField;
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, assign) BOOL sending;
@end

@implementation BSWriteReviewViewController

+ (void)presentForApp:(NSDictionary *)app from:(UIViewController *)presenter
{
	BSWriteReviewViewController *vc = [BSWriteReviewViewController new];
	vc.app = app;
	UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
	nav.modalPresentationStyle = UIModalPresentationFormSheet;
	[presenter presentViewController:nav animated:YES completion:nil];
}

- (long long)appId { return [self.app[@"appId"] longLongValue]; }

- (void)viewDidLoad
{
	[super viewDidLoad];
	self.view.backgroundColor = [UIColor systemGroupedBackgroundColor];
	self.title = BSL(@"Write a Review");
	self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(cancel)];
	self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:BSL(@"Send") style:UIBarButtonItemStyleDone target:self action:@selector(send)];

	self.scrollView = [UIScrollView new];
	self.scrollView.translatesAutoresizingMaskIntoConstraints = NO;
	self.scrollView.keyboardDismissMode = UIScrollViewKeyboardDismissModeInteractive;
	self.scrollView.alwaysBounceVertical = YES;
	[self.view addSubview:self.scrollView];

	UIStackView *stack = [UIStackView new];
	stack.axis = UILayoutConstraintAxisVertical;
	stack.spacing = 14;
	stack.translatesAutoresizingMaskIntoConstraints = NO;
	[self.scrollView addSubview:stack];
	UILayoutGuide *content = self.scrollView.contentLayoutGuide, *frame = self.scrollView.frameLayoutGuide;
	[NSLayoutConstraint activateConstraints:@[
		[self.scrollView.topAnchor constraintEqualToAnchor:self.view.topAnchor],
		[self.scrollView.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor],
		[self.scrollView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
		[self.scrollView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
		[stack.topAnchor constraintEqualToAnchor:content.topAnchor constant:20],
		[stack.bottomAnchor constraintEqualToAnchor:content.bottomAnchor constant:-20],
		[stack.leadingAnchor constraintEqualToAnchor:frame.leadingAnchor constant:20],
		[stack.trailingAnchor constraintEqualToAnchor:frame.trailingAnchor constant:-20],
	]];

	// Uygulama adı
	UILabel *name = [UILabel new];
	name.text = self.app[@"name"] ?: [NSString stringWithFormat:@"ID %lld", self.appId];
	name.font = [UIFont systemFontOfSize:20 weight:UIFontWeightSemibold];
	name.textAlignment = NSTextAlignmentCenter;
	name.numberOfLines = 2;
	[stack addArrangedSubview:name];

	// Yıldızlar
	NSMutableArray *buttons = [NSMutableArray array];
	UIStackView *stars = [UIStackView new];
	stars.spacing = 10;
	for (NSInteger i = 1; i <= 5; i++) {
		UIButton *b = [UIButton buttonWithType:UIButtonTypeSystem];
		b.tag = i;
		b.tintColor = [UIColor systemOrangeColor];
		[b addTarget:self action:@selector(starTapped:) forControlEvents:UIControlEventTouchUpInside];
		[b.widthAnchor constraintEqualToConstant:44].active = YES;
		[b.heightAnchor constraintEqualToConstant:44].active = YES;
		[buttons addObject:b];
		[stars addArrangedSubview:b];
	}
	self.starButtons = buttons;
	UIStackView *starRow = [[UIStackView alloc] initWithArrangedSubviews:@[stars]];
	starRow.alignment = UIStackViewAlignmentCenter;
	starRow.axis = UILayoutConstraintAxisVertical;
	[stack addArrangedSubview:starRow];
	self.ratingLabel = [self footnote:@""];
	self.ratingLabel.textAlignment = NSTextAlignmentCenter;
	[stack addArrangedSubview:self.ratingLabel];

	// Başlık, yorum, takma ad
	self.titleField = [self field:BSL(@"Title")];
	[stack addArrangedSubview:self.titleField];

	self.bodyView = [UITextView new];
	self.bodyView.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
	self.bodyView.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
	self.bodyView.layer.cornerRadius = 10;
	self.bodyView.textContainerInset = UIEdgeInsetsMake(10, 8, 10, 8);
	self.bodyView.delegate = self;
	[self.bodyView.heightAnchor constraintGreaterThanOrEqualToConstant:180].active = YES;
	self.bodyPlaceholder = [UILabel new];
	self.bodyPlaceholder.text = BSL(@"Review (optional)");
	self.bodyPlaceholder.textColor = [UIColor placeholderTextColor];
	self.bodyPlaceholder.font = self.bodyView.font;
	self.bodyPlaceholder.translatesAutoresizingMaskIntoConstraints = NO;
	[self.bodyView addSubview:self.bodyPlaceholder];
	[NSLayoutConstraint activateConstraints:@[
		[self.bodyPlaceholder.topAnchor constraintEqualToAnchor:self.bodyView.topAnchor constant:10],
		[self.bodyPlaceholder.leadingAnchor constraintEqualToAnchor:self.bodyView.leadingAnchor constant:13],
	]];
	[stack addArrangedSubview:self.bodyView];

	self.nicknameField = [self field:BSL(@"Nickname (optional)")];
	self.nicknameField.autocapitalizationType = UITextAutocapitalizationTypeNone;
	[stack addArrangedSubview:self.nicknameField];
	[stack addArrangedSubview:[self footnote:BSL(@"Apple asks for a nickname only for your first review; it is shown with your reviews.")]];
	[stack addArrangedSubview:[self footnote:BSL(@"Sent from BaklavaStore with the Apple ID signed in on this device. Leave the title and review empty to give only stars. The review appears on that account's country App Store after Apple checks it, which can take a while. Writing again for the same app replaces your previous review.")]];

	// Önceki yorum varsa doldur
	NSDictionary *mine = [BSReviews myReviewForAppId:self.appId];
	self.rating = [mine[@"rating"] integerValue];
	self.titleField.text = mine[@"title"];
	self.bodyView.text = mine[@"body"];
	self.nicknameField.text = mine[@"nickname"];
	[self updateStars];
	[self textViewDidChange:self.bodyView];
}

- (UITextField *)field:(NSString *)placeholder
{
	UITextField *f = [UITextField new];
	f.placeholder = placeholder;
	f.borderStyle = UITextBorderStyleNone;
	f.backgroundColor = [UIColor secondarySystemGroupedBackgroundColor];
	f.layer.cornerRadius = 10;
	f.leftView = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 12, 1)];
	f.leftViewMode = UITextFieldViewModeAlways;
	f.clearButtonMode = UITextFieldViewModeWhileEditing;
	[f.heightAnchor constraintEqualToConstant:44].active = YES;
	return f;
}

- (UILabel *)footnote:(NSString *)text
{
	UILabel *l = [UILabel new];
	l.text = text;
	l.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
	l.textColor = [UIColor secondaryLabelColor];
	l.numberOfLines = 0;
	return l;
}

- (void)textViewDidChange:(UITextView *)textView
{
	self.bodyPlaceholder.hidden = textView.text.length > 0;
}

- (void)starTapped:(UIButton *)sender
{
	self.rating = sender.tag;
	[self updateStars];
	[[UISelectionFeedbackGenerator new] selectionChanged];
}

- (void)updateStars
{
	UIImageSymbolConfiguration *config = [UIImageSymbolConfiguration configurationWithPointSize:32 weight:UIImageSymbolWeightRegular];
	for (UIButton *b in self.starButtons)
		[b setImage:[UIImage systemImageNamed:b.tag <= self.rating ? @"star.fill" : @"star" withConfiguration:config] forState:UIControlStateNormal];
	NSArray *words = @[BSL(@"Tap a star to rate"), BSL(@"1 star"), BSL(@"2 stars"), BSL(@"3 stars"), BSL(@"4 stars"), BSL(@"5 stars")];
	self.ratingLabel.text = words[MAX(0, MIN(self.rating, 5))];
	self.navigationItem.rightBarButtonItem.enabled = self.rating > 0 && !self.sending;
}

- (void)cancel
{
	[self dismissViewControllerAnimated:YES completion:nil];
}

- (void)send
{
	if (self.rating < 1 || self.sending) return;
	NSString *title = self.titleField.text ?: @"", *body = self.bodyView.text ?: @"";
	BOOL hasText = [title stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].length || [body stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].length;
	if (hasText && (![title stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].length || ![body stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]].length)) {
		[self alert:BSL(@"Title and review are both needed") message:BSL(@"Apple needs both a title and a review. To give only stars, leave both empty.") done:NO];
		return;
	}
	[self.view endEditing:YES];
	self.sending = YES;
	[self updateStars];
	UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
	[spinner startAnimating];
	UIBarButtonItem *sendItem = self.navigationItem.rightBarButtonItem;
	self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithCustomView:spinner];
	__weak typeof(self) weakSelf = self;
	[BSReviews submitReviewForAppId:self.appId rating:self.rating title:title body:body nickname:self.nicknameField.text completion:^(BOOL ok, NSString *message) {
		typeof(self) strongSelf = weakSelf;
		if (!strongSelf) return;
		strongSelf.sending = NO;
		strongSelf.navigationItem.rightBarButtonItem = sendItem;
		[strongSelf updateStars];
		if (ok) {
			if (strongSelf.onSent) strongSelf.onSent();
			NSString *text = hasText ? BSL(@"Your review was sent. It appears on the App Store after Apple checks it.") : BSL(@"Your rating was sent.");
			if (message.length) text = [text stringByAppendingFormat:@"\n\n%@", message];
			[strongSelf alert:BSL(@"Sent") message:text done:YES];
		} else {
			NSString *text = [NSString stringWithFormat:@"%@\n\n%@", message ?: BSL(@"Unknown error"), BSL(@"The details are in the log (Settings → Share log).")];
			[strongSelf alert:BSL(@"Couldn't send") message:text done:NO];
		}
	}];
}

- (void)alert:(NSString *)title message:(NSString *)message done:(BOOL)done
{
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:BSL(@"OK") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		if (done) [self dismissViewControllerAnimated:YES completion:nil];
	}]];
	[self presentViewController:alert animated:YES completion:nil];
}

@end
