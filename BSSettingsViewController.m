#import "BSSettingsViewController.h"
#import "BSLocalization.h"
#import "BSStore.h"
#import "BSiTunesVersions.h"
#import "BSBackupsViewController.h"
#import "BSInstaller.h"
#import "BSAppSync.h"
#import "BSAccount.h"

NSString *const BSStoreCountryDidChangeNotification = @"BSStoreCountryDidChange";

typedef NS_ENUM(NSInteger, BSSettingsSection) {
	BSSettingsSectionAccount = 0,
	BSSettingsSectionStore,
	BSSettingsSectionVersions,
	BSSettingsSectionInstall,
	BSSettingsSectionData,
	BSSettingsSectionAbout,
	BSSettingsSectionCount
};

@interface BSSettingsViewController ()
@property (nonatomic, assign) BOOL showFullAppleId;
@property (nonatomic, copy) NSArray<NSDictionary *> *accountRows;
@end

@implementation BSSettingsViewController

- (instancetype)init
{
	return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad
{
	[super viewDidLoad];
	self.title = BSL(@"Settings");
	[self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"Cell"];
	// App Store'da hesap değiştirilip geri dönülünce hesap bölümü yenilensin
	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refresh) name:UIApplicationWillEnterForegroundNotification object:nil];
}

- (void)dealloc
{
	[[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)refresh
{
	[self rebuildAccountRows];
	[self.tableView reloadData];
}

// Hesabın mağazası BaklavaStore'da seçili ülkeden farklı mı?
- (BOOL)accountCountryDiffers
{
	NSString *account = [BSAccount countryCode];
	return account && ![account isEqualToString:[BSStore storeCountry]];
}

- (void)openAppStore
{
	[[UIApplication sharedApplication] openURL:[NSURL URLWithString:@"itms-apps://apps.apple.com"] options:@{} completionHandler:nil];
}

// Uzun kimlikleri gizlemek için: "ABCD1234…" (eye açıkken tamamı)
- (NSString *)mask:(NSString *)value
{
	if (value.length <= 10 || self.showFullAppleId) return value;
	return [[value substringToIndex:8] stringByAppendingString:@"…"];
}

// Hesap bölümü satırlarını baştan kurar (oturum okunabildiyse ayrıntılı).
- (void)rebuildAccountRows
{
	NSMutableArray *rows = [NSMutableArray array];
	if (![BSAccount isSignedIn]) {
		[rows addObject:@{@"title": BSL(@"Account couldn't be read"), @"value": BSL(@"Check in the App Store"),
		                  @"image": @"person.crop.circle.badge.questionmark", @"disclosure": @YES, @"action": @"appstore"}];
		self.accountRows = rows;
		return;
	}

	// Kimlik (ad + e-posta; göz ile tam/gizli)
	[rows addObject:@{@"title": [BSAccount displayName] ?: BSL(@"Apple ID"),
	                  @"value": (self.showFullAppleId ? [BSAccount appleId] : [BSAccount maskedAppleId]) ?: @"",
	                  @"image": @"person.crop.circle.fill", @"tint": [UIColor systemBlueColor],
	                  @"eye": @YES, @"action": @"email"}];

	// Hesabın mağazası
	NSString *code = [BSAccount countryCode];
	NSString *store = code ? [NSString stringWithFormat:@"%@ (%@)", [self countryName:code], code.uppercaseString]
	                       : ([BSAccount storefrontCountryCode] ?: BSL(@"Unknown"));
	[rows addObject:@{@"title": BSL(@"Account's App Store"), @"value": store, @"image": @"globe.europe.africa"}];

	// Storefront kimliği
	if ([BSAccount storefrontId].length)
		[rows addObject:@{@"title": BSL(@"Storefront ID"), @"value": [BSAccount storefrontId], @"image": @"number"}];

	// Cihaz kimliği (iTunes GUID) — uzun olduğu için göz ile gizli
	NSString *guid = [BSAccount deviceGUID];
	if (guid.length)
		[rows addObject:@{@"title": BSL(@"Device ID (for the Store)"), @"value": [self mask:guid], @"image": @"ipad.and.iphone", @"eye": @YES}];

	// Ülke farkı varsa düzeltme
	if ([self accountCountryDiffers])
		[rows addObject:@{@"title": BSLF(@"Use %@ in BaklavaStore", [self countryName:[BSAccount countryCode]]),
		                  @"image": @"arrow.triangle.2.circlepath", @"blue": @YES, @"action": @"useCountry"}];

	// Hesabı değiştir
	[rows addObject:@{@"title": BSL(@"Switch account in the App Store"), @"image": @"arrow.up.forward.app", @"blue": @YES, @"action": @"appstore"}];

	self.accountRows = rows;
}

- (void)viewWillAppear:(BOOL)animated
{
	[super viewWillAppear:animated];
	[self refresh];
}

#pragma mark - Menüler

- (UIMenu *)installMethodMenu
{
	BSInstallMethod current = [BSInstaller defaultMethod];
	NSMutableArray *actions = [NSMutableArray array];
	BOOL appSync = [BSAppSync isUsable];
	for (NSNumber *m in @[@(BSInstallMethodAsk), @(BSInstallMethodAppStore), @(BSInstallMethodInstalld), @(BSInstallMethodAppSync)]) {
		BSInstallMethod method = (BSInstallMethod)m.integerValue;
		UIAction *a = [UIAction actionWithTitle:[BSInstaller titleForMethod:method] image:nil identifier:nil handler:^(UIAction *action) {
			[BSInstaller setDefaultMethod:method];
			[self.tableView reloadSections:[NSIndexSet indexSetWithIndex:BSSettingsSectionInstall] withRowAnimation:UITableViewRowAnimationNone];
		}];
		if (method == BSInstallMethodAppSync && !appSync) {
			a.attributes = UIMenuElementAttributesDisabled;
			a.subtitle = [BSAppSync stateTitle];
		}
		a.state = method == current ? UIMenuElementStateOn : UIMenuElementStateOff;
		[actions addObject:a];
	}
	return [UIMenu menuWithTitle:BSL(@"Default install method") children:actions];
}


- (NSString *)languageTitle
{
	NSString *chosen = [BSLocalization preferredLanguage];
	return chosen ? [BSLocalization displayNameForLanguage:chosen] : BSL(@"Automatic (device language)");
}

- (UIMenu *)languageMenu
{
	NSString *chosen = [BSLocalization preferredLanguage];
	NSMutableArray *actions = [NSMutableArray array];
	UIAction *automatic = [UIAction actionWithTitle:BSL(@"Automatic (device language)") image:nil identifier:nil handler:^(UIAction *a) {
		[BSLocalization setPreferredLanguage:nil];   // arayüz yeni dille baştan kurulur (SceneDelegate)
	}];
	automatic.state = chosen ? UIMenuElementStateOff : UIMenuElementStateOn;
	[actions addObject:automatic];
	for (NSString *lang in [BSLocalization availableLanguages]) {
		UIAction *a = [UIAction actionWithTitle:[BSLocalization displayNameForLanguage:lang] image:nil identifier:nil handler:^(UIAction *action) {
			[BSLocalization setPreferredLanguage:lang];
		}];
		a.state = [chosen isEqualToString:lang] ? UIMenuElementStateOn : UIMenuElementStateOff;
		[actions addObject:a];
	}
	return [UIMenu menuWithTitle:@"" children:actions];
}

- (NSString *)countryName:(NSString *)code
{
	NSLocale *locale = [NSLocale localeWithLocaleIdentifier:[BSLocalization currentLanguage]];
	return [locale displayNameForKey:NSLocaleCountryCode value:code.uppercaseString] ?: code.uppercaseString;
}

- (NSString *)countryTitle
{
	NSString *chosen = [BSStore preferredStoreCountry];
	if (chosen) return [self countryName:chosen];
	NSString *device = [[NSLocale currentLocale] objectForKey:NSLocaleCountryCode] ?: @"US";
	return BSLF(@"Automatic (%@)", [self countryName:device]);
}

- (UIMenu *)countryMenu
{
	NSString *chosen = [BSStore preferredStoreCountry];
	__weak typeof(self) weakSelf = self;
	void (^choose)(NSString *) = ^(NSString *code) {
		[BSStore setPreferredStoreCountry:code];
		[[NSNotificationCenter defaultCenter] postNotificationName:BSStoreCountryDidChangeNotification object:nil];
		[weakSelf.tableView reloadData];
	};
	NSString *device = [[NSLocale currentLocale] objectForKey:NSLocaleCountryCode] ?: @"US";
	UIAction *automatic = [UIAction actionWithTitle:BSLF(@"Automatic (%@)", [self countryName:device]) image:nil identifier:nil handler:^(UIAction *a) { choose(nil); }];
	automatic.state = chosen ? UIMenuElementStateOff : UIMenuElementStateOn;
	NSMutableArray *countries = [NSMutableArray array];
	for (NSString *code in [BSStore selectableStoreCountries]) {
		UIAction *a = [UIAction actionWithTitle:[NSString stringWithFormat:@"%@ (%@)", [self countryName:code], code.uppercaseString] image:nil identifier:nil handler:^(UIAction *action) { choose(code); }];
		a.state = [chosen isEqualToString:code] ? UIMenuElementStateOn : UIMenuElementStateOff;
		[countries addObject:a];
	}
	[countries sortUsingComparator:^NSComparisonResult(UIAction *x, UIAction *y) { return [x.title localizedCaseInsensitiveCompare:y.title]; }];
	[countries insertObject:automatic atIndex:0];
	return [UIMenu menuWithTitle:@"" children:countries];
}

// Satırın sağında, dokununca menü açan değer düğmesi
- (UIButton *)menuButton:(NSString *)title menu:(UIMenu *)menu
{
	UIButtonConfiguration *config = [UIButtonConfiguration plainButtonConfiguration];
	config.title = title;
	config.image = [UIImage systemImageNamed:@"chevron.up.chevron.down" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:12]];
	config.imagePlacement = NSDirectionalRectEdgeTrailing;
	config.imagePadding = 4;
	config.baseForegroundColor = [UIColor secondaryLabelColor];
	config.contentInsets = NSDirectionalEdgeInsetsZero;
	UIButton *button = [UIButton buttonWithConfiguration:config primaryAction:nil];
	button.menu = menu;
	button.showsMenuAsPrimaryAction = YES;
	[button sizeToFit];
	return button;
}

#pragma mark - Tablo

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
	return BSSettingsSectionCount;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
	switch (section) {
		case BSSettingsSectionAccount: return self.accountRows.count;
		case BSSettingsSectionStore: return 2;
		case BSSettingsSectionVersions: return 1;
		case BSSettingsSectionInstall: return 3;
		case BSSettingsSectionData: return 3;
		default: return 2;
	}
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
	switch (section) {
		case BSSettingsSectionAccount: return BSL(@"Account");
		case BSSettingsSectionStore: return BSL(@"General");
		case BSSettingsSectionVersions: return BSL(@"Version list");
		case BSSettingsSectionInstall: return BSL(@"Installation");
		case BSSettingsSectionData: return BSL(@"Backups and log");
		default: return BSL(@"About");
	}
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
	switch (section) {
		case BSSettingsSectionAccount:
			if (![BSAccount isSignedIn]) return BSL(@"BaklavaStore couldn't read the App Store account on this device. The device may still be signed in — downloads use its session either way. Check or sign in from the App Store or Settings → your name → Media & Purchases. BaklavaStore never asks for your password.");
			if ([self accountCountryDiffers]) return BSLF(@"Your account is from the %@ App Store, but BaklavaStore shows the %@ store. Search and version lists come from the chosen country; downloads always use your account's store, so some apps may not download.", [self countryName:[BSAccount countryCode]], [self countryName:[BSStore storeCountry]]);
			return BSL(@"BaklavaStore uses this account and never asks for your password. To switch accounts, use the App Store or Settings → your name → Media & Purchases.");
		case BSSettingsSectionStore: return BSL(@"BaklavaStore doesn't ask you to sign in: it uses this device's App Store account. Search results, app details and icons come from the App Store of the chosen country. All data comes only from Apple.");
		case BSSettingsSectionVersions: return BSL(@"iOS 15 and later don't install versions with an old code signature. When this is on, signatures are checked together with the build and date by downloading only the end of each version's executable (usually under 2 MB).");
		case BSSettingsSectionInstall: return [BSAppSync stateDetail];
		case BSSettingsSectionData: return BSL(@"The log (BaklavaStore-log.txt) records what BaklavaStore asked Apple and what it got back. Share it when you report a problem.");
		default: return nil;
	}
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
	UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Cell" forIndexPath:indexPath];
	UIListContentConfiguration *content = [UIListContentConfiguration valueCellConfiguration];
	cell.accessoryView = nil;
	cell.accessoryType = UITableViewCellAccessoryNone;
	cell.selectionStyle = UITableViewCellSelectionStyleDefault;
	switch (indexPath.section) {
		case BSSettingsSectionStore:
			cell.selectionStyle = UITableViewCellSelectionStyleNone;
			if (indexPath.row == 0) {
				content.text = BSL(@"Language");
				content.image = [UIImage systemImageNamed:@"character.bubble"];
				cell.accessoryView = [self menuButton:[self languageTitle] menu:[self languageMenu]];
			} else {
				content.text = BSL(@"App Store country");
				content.image = [UIImage systemImageNamed:@"flag"];
				cell.accessoryView = [self menuButton:[self countryTitle] menu:[self countryMenu]];
			}
			break;
		case BSSettingsSectionAccount: {
			NSDictionary *row = indexPath.row < self.accountRows.count ? self.accountRows[indexPath.row] : @{};
			BOOL hasValue = [row[@"value"] length] > 0;
			content = hasValue ? [UIListContentConfiguration subtitleCellConfiguration] : [UIListContentConfiguration cellConfiguration];
			content.text = row[@"title"];
			if (hasValue) {
				content.secondaryText = row[@"value"];
				content.secondaryTextProperties.color = [UIColor secondaryLabelColor];
			}
			if (row[@"image"]) content.image = [UIImage systemImageNamed:row[@"image"]];
			if (row[@"tint"]) content.imageProperties.tintColor = row[@"tint"];
			if ([row[@"blue"] boolValue]) content.textProperties.color = [UIColor systemBlueColor];
			if ([row[@"eye"] boolValue]) {
				UIImageView *eye = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:self.showFullAppleId ? @"eye.slash" : @"eye"]];
				eye.tintColor = [UIColor tertiaryLabelColor];
				cell.accessoryView = eye;
			}
			if ([row[@"disclosure"] boolValue]) cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
			if (!row[@"action"]) cell.selectionStyle = UITableViewCellSelectionStyleNone;
			break;
		}
		case BSSettingsSectionVersions: {
			cell.selectionStyle = UITableViewCellSelectionStyleNone;
			content.text = BSL(@"Check code signatures automatically");
			content.image = [UIImage systemImageNamed:@"signature"];
			UISwitch *toggle = [UISwitch new];
			toggle.on = [BSiTunesVersions autoSignatureCheck];
			[toggle addAction:[UIAction actionWithHandler:^(UIAction *a) {
				[BSiTunesVersions setAutoSignatureCheck:((UISwitch *)a.sender).isOn];
			}] forControlEvents:UIControlEventValueChanged];
			cell.accessoryView = toggle;
			break;
		}
		case BSSettingsSectionInstall:
			cell.selectionStyle = UITableViewCellSelectionStyleNone;
			if (indexPath.row == 0) {
				content.text = BSL(@"Default install method");
				content.image = [UIImage systemImageNamed:@"square.and.arrow.down.on.square"];
				cell.accessoryView = [self menuButton:[BSInstaller titleForMethod:[BSInstaller defaultMethod]] menu:[self installMethodMenu]];
			} else if (indexPath.row == 2) {
				content = [UIListContentConfiguration subtitleCellConfiguration];
				content.text = BSL(@"Back up before downgrading");
				content.secondaryText = BSL(@"When installing an older version over an installed app");
				content.image = [UIImage systemImageNamed:@"arrow.down.circle"];
				UISwitch *toggle = [UISwitch new];
				toggle.on = [BSInstaller safeDowngrade];
				[toggle addAction:[UIAction actionWithHandler:^(UIAction *a) {
					[BSInstaller setSafeDowngrade:((UISwitch *)a.sender).isOn];
				}] forControlEvents:UIControlEventValueChanged];
				cell.accessoryView = toggle;
			} else {
				BSAppSyncState state = [BSAppSync state];
				content = [UIListContentConfiguration valueCellConfiguration];
				content.text = @"AppSync Unified";
				content.secondaryText = [BSAppSync stateTitle];
				content.image = [UIImage systemImageNamed:@"checkmark.seal"];
				UIColor *color = state == BSAppSyncStateReady ? [UIColor systemGreenColor] : state == BSAppSyncStateMissing ? [UIColor secondaryLabelColor] : [UIColor systemOrangeColor];
				content.secondaryTextProperties.color = color;
				content.imageProperties.tintColor = color;
				if (state == BSAppSyncStateNeedsRespring) {
					UIButtonConfiguration *config = [UIButtonConfiguration tintedButtonConfiguration];
					config.title = BSL(@"Respring");
					config.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
					UIButton *button = [UIButton buttonWithConfiguration:config primaryAction:[UIAction actionWithHandler:^(UIAction *a) { [self confirmRespring]; }]];
					[button sizeToFit];
					cell.accessoryView = button;
				}
			}
			break;
		case BSSettingsSectionData:
			if (indexPath.row == 0) {
				content.text = BSL(@"Backups");
				content.image = [UIImage systemImageNamed:@"archivebox"];
				cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
			} else if (indexPath.row == 1) {
				content.text = BSL(@"Share log");
				content.image = [UIImage systemImageNamed:@"square.and.arrow.up"];
			} else {
				content.text = BSL(@"Clear log");
				content.image = [UIImage systemImageNamed:@"trash"];
				content.textProperties.color = [UIColor systemRedColor];
				content.imageProperties.tintColor = [UIColor systemRedColor];
			}
			break;
		default:
			if (indexPath.row == 0) {
				content.text = @"BaklavaStore";
				NSDictionary *info = [NSBundle mainBundle].infoDictionary;
				content.secondaryText = [NSString stringWithFormat:@"%@ (%@)", info[@"CFBundleShortVersionString"] ?: @"?", info[@"CFBundleVersion"] ?: @"?"];
				content.image = [UIImage systemImageNamed:@"info.circle"];
				cell.selectionStyle = UITableViewCellSelectionStyleNone;
			} else {
				content.text = @"GitHub";
				content.secondaryText = @"TurkArsivciES/BaklavaStore";
				content.image = [UIImage systemImageNamed:@"chevron.left.forwardslash.chevron.right"];
				cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
			}
			break;
	}
	cell.contentConfiguration = content;
	return cell;
}

- (void)confirmRespring
{
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:BSL(@"Respring?")
	                                                               message:BSL(@"The home screen will restart and open apps will close.")
	                                                        preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
	[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Respring") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
		NSString *problem = [BSAppSync respring];
		if (!problem) return;
		UIAlertController *fail = [UIAlertController alertControllerWithTitle:BSL(@"Couldn't respring") message:problem preferredStyle:UIAlertControllerStyleAlert];
		[fail addAction:[UIAlertAction actionWithTitle:BSL(@"OK") style:UIAlertActionStyleCancel handler:nil]];
		[self presentViewController:fail animated:YES completion:nil];
	}]];
	[self presentViewController:alert animated:YES completion:nil];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
	[tableView deselectRowAtIndexPath:indexPath animated:YES];
	UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
	if (indexPath.section == BSSettingsSectionAccount) {
		NSString *action = indexPath.row < self.accountRows.count ? self.accountRows[indexPath.row][@"action"] : nil;
		if ([action isEqual:@"email"]) {
			self.showFullAppleId = !self.showFullAppleId;
			[self rebuildAccountRows];
			[tableView reloadSections:[NSIndexSet indexSetWithIndex:BSSettingsSectionAccount] withRowAnimation:UITableViewRowAnimationNone];
		} else if ([action isEqual:@"useCountry"]) {
			[BSStore setPreferredStoreCountry:[BSAccount countryCode]];
			[[NSNotificationCenter defaultCenter] postNotificationName:BSStoreCountryDidChangeNotification object:nil];
			[self refresh];
		} else if ([action isEqual:@"appstore"]) {
			[self openAppStore];
		}
		return;
	}
	if (indexPath.section == BSSettingsSectionData) {
		if (indexPath.row == 0) {
			[self.navigationController pushViewController:[[BSBackupsViewController alloc] initWithBundleId:nil] animated:YES];
		} else if (indexPath.row == 1) {
			NSString *path = [BSiTunesVersions prepareLogForSharing];
			if (!path) {
				UIAlertController *alert = [UIAlertController alertControllerWithTitle:BSL(@"Couldn't share the log") message:BSL(@"The log file couldn't be prepared.") preferredStyle:UIAlertControllerStyleAlert];
				[alert addAction:[UIAlertAction actionWithTitle:BSL(@"OK") style:UIAlertActionStyleCancel handler:nil]];
				[self presentViewController:alert animated:YES completion:nil];
				return;
			}
			UIActivityViewController *share = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:path]] applicationActivities:nil];
			share.popoverPresentationController.sourceView = cell;
			share.popoverPresentationController.sourceRect = cell.bounds;
			[self presentViewController:share animated:YES completion:nil];
		} else {
			UIAlertController *alert = [UIAlertController alertControllerWithTitle:BSL(@"Clear the log?")
			                                                               message:BSL(@"All records in BaklavaStore-log.txt will be deleted. If you are reporting a problem, share the log first.")
			                                                        preferredStyle:UIAlertControllerStyleAlert];
			[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
			[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Clear") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
				[BSiTunesVersions clearLog];
			}]];
			[self presentViewController:alert animated:YES completion:nil];
		}
	} else if (indexPath.section == BSSettingsSectionAbout && indexPath.row == 1) {
		[[UIApplication sharedApplication] openURL:[NSURL URLWithString:@"https://github.com/TurkArsivciES/BaklavaStore"] options:@{} completionHandler:nil];
	}
}

@end
