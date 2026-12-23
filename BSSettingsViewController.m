#import "BSSettingsViewController.h"
#import "BSLocalization.h"
#import "BSStore.h"
#import "BSiTunesVersions.h"
#import "BSBackupsViewController.h"

NSString *const BSStoreCountryDidChangeNotification = @"BSStoreCountryDidChange";

typedef NS_ENUM(NSInteger, BSSettingsSection) {
	BSSettingsSectionStore = 0,
	BSSettingsSectionVersions,
	BSSettingsSectionData,
	BSSettingsSectionAbout,
	BSSettingsSectionCount
};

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
}

- (void)viewWillAppear:(BOOL)animated
{
	[super viewWillAppear:animated];
	[self.tableView reloadData];
}

#pragma mark - Menüler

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
		case BSSettingsSectionStore: return 2;
		case BSSettingsSectionVersions: return 1;
		case BSSettingsSectionData: return 3;
		default: return 2;
	}
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
	switch (section) {
		case BSSettingsSectionStore: return BSL(@"General");
		case BSSettingsSectionVersions: return BSL(@"Version list");
		case BSSettingsSectionData: return BSL(@"Backups and log");
		default: return BSL(@"About");
	}
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
	switch (section) {
		case BSSettingsSectionStore: return BSL(@"BaklavaStore doesn't ask you to sign in: it uses this device's App Store account. Search results, app details and icons come from the App Store of the chosen country. All data comes only from Apple.");
		case BSSettingsSectionVersions: return BSL(@"iOS 15 and later don't install versions with an old code signature. When this is on, signatures are checked together with the build and date by downloading only the end of each version's executable (usually under 2 MB).");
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

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
	[tableView deselectRowAtIndexPath:indexPath animated:YES];
	UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];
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
