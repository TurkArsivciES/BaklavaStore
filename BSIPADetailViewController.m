#import "BSIPADetailViewController.h"
#import "BSLibraryViewController.h"
#import "BSIPALibrary.h"
#import "BSStore.h"
#import "BSInstallWatcher.h"
#import "BSFavorites.h"
#import "BSLocalization.h"
#import "UIViewController+BSAlerts.h"
#import "BSInstaller.h"
#import "BSIPAEditor.h"
#import "BSIPAEditViewController.h"
#import "BSAppSync.h"

// Tablodaki bir satır: bilgi satırı (title + value) ya da işlem satırı (action)
@interface BSDetailRow : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *value;
@property (nonatomic, copy) NSString *icon;          // SF Symbol (işlem satırları)
@property (nonatomic) BOOL destructive;
@property (nonatomic) BOOL secret;                  // Apple ID gibi: dokununca açılır
@property (nonatomic, copy) void (^action)(UIView *sourceView);
@end
@implementation BSDetailRow
@end

@interface BSDetailSection : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *footer;
@property (nonatomic, strong) NSMutableArray<BSDetailRow *> *rows;
@end
@implementation BSDetailSection
@end

@interface BSIPADetailViewController ()
@property (nonatomic, strong) BSIPAInfo *info;
@property (nonatomic, strong) NSArray<BSDetailSection *> *sections;
@property (nonatomic) BOOL revealSecret;
@property (nonatomic, copy) NSArray<NSString *> *edits;   // BaklavaStore'da düzenlendiyse değişiklikler
@end

@implementation BSIPADetailViewController

- (instancetype)initWithInfo:(BSIPAInfo *)info
{
	self = [super initWithStyle:UITableViewStyleInsetGrouped];
	if (self) _info = info;
	return self;
}

- (void)viewDidLoad
{
	[super viewDidLoad];
	self.title = self.info.name ?: self.info.fileName;
	self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
	[self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"Cell"];
	self.tableView.tableHeaderView = [self makeHeader];
	[self buildSections];
}

#pragma mark - Başlık (ikon + ad)

- (UIView *)makeHeader
{
	UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 320, 170)];
	UIImageView *icon = [[UIImageView alloc] initWithImage:BSIconForIPA(self.info)];
	icon.translatesAutoresizingMaskIntoConstraints = NO;
	icon.layer.cornerRadius = 18;
	icon.layer.cornerCurve = kCACornerCurveContinuous;
	icon.clipsToBounds = YES;
	icon.contentMode = UIViewContentModeScaleAspectFit;

	UILabel *name = [UILabel new];
	name.translatesAutoresizingMaskIntoConstraints = NO;
	name.text = self.info.name ?: self.info.fileName;
	name.font = [UIFont systemFontOfSize:22 weight:UIFontWeightBold];
	name.textAlignment = NSTextAlignmentCenter;
	name.adjustsFontSizeToFitWidth = YES;
	name.minimumScaleFactor = 0.6;

	UILabel *sub = [UILabel new];
	sub.translatesAutoresizingMaskIntoConstraints = NO;
	NSMutableArray *parts = [NSMutableArray array];
	if (self.info.version) [parts addObject:[@"v" stringByAppendingString:self.info.version]];
	[parts addObject:[NSByteCountFormatter stringFromByteCount:(long long)self.info.fileSize countStyle:NSByteCountFormatterCountStyleFile]];
	sub.text = [parts componentsJoinedByString:@" · "];
	sub.font = [UIFont systemFontOfSize:15];
	sub.textColor = [UIColor secondaryLabelColor];
	sub.textAlignment = NSTextAlignmentCenter;

	[header addSubview:icon];
	[header addSubview:name];
	[header addSubview:sub];
	[NSLayoutConstraint activateConstraints:@[
		[icon.topAnchor constraintEqualToAnchor:header.topAnchor constant:16],
		[icon.centerXAnchor constraintEqualToAnchor:header.centerXAnchor],
		[icon.widthAnchor constraintEqualToConstant:80],
		[icon.heightAnchor constraintEqualToConstant:80],
		[name.topAnchor constraintEqualToAnchor:icon.bottomAnchor constant:10],
		[name.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:20],
		[name.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-20],
		[sub.topAnchor constraintEqualToAnchor:name.bottomAnchor constant:4],
		[sub.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:20],
		[sub.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-20],
	]];
	return header;
}

#pragma mark - Bölümler

- (BSDetailSection *)sectionWithTitle:(NSString *)title
{
	BSDetailSection *s = [BSDetailSection new];
	s.title = title;
	s.rows = [NSMutableArray array];
	return s;
}

- (void)add:(BSDetailSection *)s title:(NSString *)title value:(NSString *)value
{
	if (value.length == 0) return;
	BSDetailRow *r = [BSDetailRow new];
	r.title = title;
	r.value = value;
	[s.rows addObject:r];
}

- (void)add:(BSDetailSection *)s action:(NSString *)title icon:(NSString *)icon destructive:(BOOL)destructive handler:(void (^)(UIView *))handler
{
	BSDetailRow *r = [BSDetailRow new];
	r.title = title;
	r.icon = icon;
	r.destructive = destructive;
	r.action = handler;
	[s.rows addObject:r];
}

- (void)buildSections
{
	BSIPAInfo *i = self.info;
	NSMutableArray *sections = [NSMutableArray array];
	__weak typeof(self) weakSelf = self;

	// İşlemler
	BSDetailSection *actions = [self sectionWithTitle:nil];
	self.edits = i.readable ? [BSIPAEditor editSummaryOfIPA:i.path] : nil;
	if (i.readable && i.bundleId.length) {
		NSString *installTitle = self.edits.count ? BSL(@"Install this IPA (AppSync Unified)") : BSL(@"Install this IPA (installd)");
		[self add:actions action:installTitle icon:@"arrow.down.app" destructive:NO handler:^(UIView *v) { [weakSelf confirmInstall]; }];
	}
	if (i.readable) {
		[self add:actions action:BSL(@"Edit Info.plist (AppSync)") icon:@"slider.horizontal.3" destructive:NO handler:^(UIView *v) { [weakSelf editPlist]; }];
	}
	if (i.itemId > 0) {
		[self add:actions action:BSL(@"Download this version from the App Store") icon:@"icloud.and.arrow.down" destructive:NO handler:^(UIView *v) { [weakSelf redownload]; }];
	}
	if (i.itemId > 0 && i.versionId > 0) {
		BOOL favorite = [BSFavorites isFavoriteVersion:i.versionId appId:i.itemId];
		[self add:actions action:favorite ? BSL(@"Remove version from Favorites") : BSL(@"Add version to Favorites")
		     icon:favorite ? @"star.slash" : @"star" destructive:NO handler:^(UIView *v) { [weakSelf toggleFavoriteVersion]; }];
	}
	[self add:actions action:BSL(@"Share") icon:@"square.and.arrow.up" destructive:NO handler:^(UIView *v) { [weakSelf share:v]; }];
	[self add:actions action:BSL(@"Delete") icon:@"trash" destructive:YES handler:^(UIView *v) { [weakSelf confirmDelete]; }];
	[sections addObject:actions];

	// BaklavaStore'da yapılan düzenlemeler
	if (self.edits.count) {
		BSDetailSection *edited = [self sectionWithTitle:BSL(@"Edited copy")];
		for (NSString *line in self.edits) {
			BSDetailRow *r = [BSDetailRow new];
			r.title = line;
			[edited.rows addObject:r];
		}
		edited.footer = BSL(@"This copy's Info.plist was changed in BaklavaStore, so its signature no longer matches: it can only be installed with AppSync Unified.");
		NSString *warn = [BSIPAEditor binaryWarningForMinimum:i.binaryMinimumOS];
		if (warn) edited.footer = [NSString stringWithFormat:@"%@\n\n%@", edited.footer, warn];
		[sections addObject:edited];
	}

	// Uygulama
	BSDetailSection *app = [self sectionWithTitle:BSL(@"App")];
	[self add:app title:BSL(@"Name") value:i.name];
	[self add:app title:BSL(@"Bundle ID") value:i.bundleId];
	[self add:app title:BSL(@"Version") value:i.version];
	[self add:app title:BSL(@"Build") value:i.build];
	[self add:app title:BSL(@"Minimum iOS") value:i.minimumOS];
	if (i.binaryMinimumOS && ![i.binaryMinimumOS isEqualToString:i.minimumOS ?: @""]) [self add:app title:BSL(@"Built for iOS") value:i.binaryMinimumOS];
	NSString *arch = [i architectureDescription];
	if (arch && [i contains32Bit]) arch = [arch stringByAppendingFormat:@" (%@)", BSL(@"includes 32-bit")];
	[self add:app title:BSL(@"Architecture") value:arch];
	NSString *enc = i.encryption == BSEncryptionFairPlay ? BSL(@"🔒 Encrypted (FairPlay)")
	              : i.encryption == BSEncryptionNone ? BSL(@"🔓 Not encrypted")
	              : BSL(@"Unknown");
	[self add:app title:BSL(@"Encryption") value:enc];
	if (i.encryption == BSEncryptionFairPlay) app.footer = BSL(@"Encrypted IPAs only work with the Apple ID that downloaded the app.");
	if (!i.readable) app.footer = BSL(@"This file couldn't be read as an IPA.");
	NSString *binaryWarning = [BSIPAEditor binaryWarningForMinimum:i.binaryMinimumOS];
	if (binaryWarning) app.footer = app.footer ? [NSString stringWithFormat:@"%@\n\n%@", app.footer, binaryWarning] : binaryWarning;
	if (app.rows.count) [sections addObject:app];

	// App Store
	if (i.hasStoreMetadata) {
		BSDetailSection *store = [self sectionWithTitle:BSL(@"App Store")];
		[self add:store title:BSL(@"Developer") value:i.artistName];
		[self add:store title:BSL(@"Category") value:i.genre];
		[self add:store title:BSL(@"Release date") value:i.releaseDate];
		[self add:store title:BSL(@"App Store ID") value:i.itemId > 0 ? [NSString stringWithFormat:@"%lld", i.itemId] : nil];
		[self add:store title:BSL(@"Version ID") value:i.versionId > 0 ? [NSString stringWithFormat:@"%lld", i.versionId] : nil];
		[self add:store title:BSL(@"Purchase date") value:i.purchaseDate];
		if (i.appleId) {
			BSDetailRow *r = [BSDetailRow new];
			r.title = BSL(@"Apple ID");
			r.value = i.appleId;
			r.secret = YES;
			[store.rows addObject:r];
		}
		if (i.versionId > 0) store.footer = BSL(@"You can use the version ID with \"Enter version ID manually\" to download this exact version again.");
		if (store.rows.count) [sections addObject:store];
	}

	// Dosya
	BSDetailSection *file = [self sectionWithTitle:BSL(@"File")];
	[self add:file title:BSL(@"File name") value:i.fileName];
	[self add:file title:BSL(@"Size") value:[NSByteCountFormatter stringFromByteCount:(long long)i.fileSize countStyle:NSByteCountFormatterCountStyleFile]];
	if (i.fileDate) [self add:file title:BSL(@"Date") value:BSLocalDateText(i.fileDate, YES)];
	if (i.hasStoreMetadata) [self add:file title:BSL(@"Personal info") value:i.hasPersonalInfo ? BSL(@"Included") : BSL(@"Removed")];
	file.footer = BSL(@"Long-press a row to copy it.");
	[sections addObject:file];

	self.sections = sections;
	[self.tableView reloadData];
}

// "ornek@icloud.com" -> "or•••@icloud.com"
- (NSString *)maskedValue:(NSString *)value
{
	NSRange at = [value rangeOfString:@"@"];
	NSUInteger keep = MIN((NSUInteger)2, at.location == NSNotFound ? value.length / 3 : at.location);
	NSString *tail = at.location == NSNotFound ? @"" : [value substringFromIndex:at.location];
	return [[value substringToIndex:keep] stringByAppendingFormat:@"•••%@", tail];
}

#pragma mark - Tablo

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
	return self.sections.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
	return self.sections[section].rows.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
	return self.sections[section].title;
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
	return self.sections[section].footer;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
	UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Cell" forIndexPath:indexPath];
	BSDetailRow *r = self.sections[indexPath.section].rows[indexPath.row];
	UIListContentConfiguration *content;
	if (r.action) {
		content = [UIListContentConfiguration cellConfiguration];
		content.text = r.title;
		content.image = [UIImage systemImageNamed:r.icon];
		UIColor *tint = r.destructive ? [UIColor systemRedColor] : [UIColor systemBlueColor];
		content.textProperties.color = tint;
		content.imageProperties.tintColor = tint;
		cell.selectionStyle = UITableViewCellSelectionStyleDefault;
	} else {
		content = [UIListContentConfiguration valueCellConfiguration];
		content.text = r.title;
		content.secondaryText = (r.secret && !self.revealSecret) ? [self maskedValue:r.value] : r.value;
		content.secondaryTextProperties.numberOfLines = 0;
		content.prefersSideBySideTextAndSecondaryText = YES;
		if (!r.value.length) content.textProperties.numberOfLines = 0;
		cell.selectionStyle = r.secret ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
	}
	cell.contentConfiguration = content;
	return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
	[tableView deselectRowAtIndexPath:indexPath animated:YES];
	BSDetailRow *r = self.sections[indexPath.section].rows[indexPath.row];
	if (r.action) {
		r.action([tableView cellForRowAtIndexPath:indexPath]);
	} else if (r.secret) {
		self.revealSecret = !self.revealSecret;
		[tableView reloadRowsAtIndexPaths:@[indexPath] withRowAnimation:UITableViewRowAnimationNone];
	}
}

// Uzun basınca "Kopyala"
- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath point:(CGPoint)point
{
	BSDetailRow *r = self.sections[indexPath.section].rows[indexPath.row];
	if (r.action || r.value.length == 0) return nil;
	NSString *value = r.value;
	return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggested) {
		UIAction *copy = [UIAction actionWithTitle:BSL(@"Copy") image:[UIImage systemImageNamed:@"doc.on.doc"] identifier:nil handler:^(UIAction *a) {
			[UIPasteboard generalPasteboard].string = value;
		}];
		return [UIMenu menuWithTitle:@"" children:@[copy]];
	}];
}

#pragma mark - İşlemler

- (void)share:(UIView *)view
{
	UIActivityViewController *vc = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:self.info.path]] applicationActivities:nil];
	[self bs_anchorPopover:vc toView:view];
	[self presentViewController:vc animated:YES completion:nil];
}

- (void)toggleFavoriteVersion
{
	BSIPAInfo *i = self.info;
	if ([BSFavorites isFavoriteVersion:i.versionId appId:i.itemId]) {
		[BSFavorites removeFavoriteVersion:i.versionId appId:i.itemId];
	} else {
		NSMutableDictionary *entry = [NSMutableDictionary dictionary];
		entry[@"appId"] = @(i.itemId);
		entry[@"versionId"] = @(i.versionId);
		entry[@"version"] = i.version ?: @"?";
		if (i.name) entry[@"name"] = i.name;
		if (i.bundleId) entry[@"bundleId"] = i.bundleId;
		[BSFavorites addFavoriteVersion:entry];
	}
	// Satırın yazısı (Ekle/Kaldır) güncellensin.
	[self buildSections];
}

- (void)redownload
{
	BSIPAInfo *i = self.info;
	NSString *label = i.version ? [NSString stringWithFormat:@"%@ %@", i.name ?: @"", i.version] : (i.name ?: @"");
	NSString *msg = i.versionId > 0 ? BSLF(@"%@ will be downloaded again from the App Store with your account. If the app is installed, you may need to delete it first.", label)
	                                 : BSL(@"This IPA has no version ID, so the latest version will be downloaded.");
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:BSL(@"Download from the App Store?") message:msg preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
	[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Download") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		[self bs_showProgress:BSL(@"Sending request…")];
		[BSStore downloadAppId:i.itemId versionId:i.versionId completion:^(NSString *errorMessage) {
			[self bs_hideProgressThen:^{
				if (errorMessage) [self bs_showAlert:BSL(@"Download failed") message:errorMessage];
				else [BSInstallWatcher watchAppId:i.itemId bundleId:i.bundleId name:i.name artworkURL:nil label:i.version];
			}];
		}];
	}]];
	[self presentViewController:alert animated:YES completion:nil];
}

- (void)editPlist
{
	BSIPAEditViewController *editor = [[BSIPAEditViewController alloc] initWithIPAPath:self.info.path];
	__weak typeof(self) weakSelf = self;
	editor.onSaved = ^(NSString *newPath) {
		BSIPAInfo *copy = [BSIPALibrary infoForPath:newPath];
		if (copy) [weakSelf.navigationController pushViewController:[[BSIPADetailViewController alloc] initWithInfo:copy] animated:YES];
	};
	UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:editor];
	nav.modalPresentationStyle = UIModalPresentationFormSheet;
	[self presentViewController:nav animated:YES completion:nil];
}

- (void)confirmInstall
{
	BSIPAInfo *i = self.info;
	if (self.edits.count && ![BSAppSync isUsable]) {
		[self bs_showAlert:BSL(@"AppSync Unified is needed") message:BSLF(@"This edited copy can only be installed with AppSync Unified. On this device: %@.\n\n%@", [BSAppSync stateTitle], [BSAppSync stateDetail])];
		return;
	}
	NSString *label = i.version ? [NSString stringWithFormat:@"%@ %@", i.name ?: i.bundleId, i.version] : (i.name ?: i.bundleId);
	NSMutableString *msg = [(self.edits.count ? BSLF(@"%@ (edited copy) will be installed with AppSync Unified. If the app really needs a newer iOS, it may crash.", label)
	                                         : BSLF(@"%@ will be installed directly with installd, without the App Store.", label)) mutableCopy];
	if (!i.hasStoreMetadata) [msg appendFormat:@"\n\n%@", BSL(@"Warning: this IPA has no App Store license data (it wasn't downloaded with BaklavaStore). If it is encrypted, the app may not open.")];
	[msg appendFormat:@"\n\n%@", BSL(@"If a newer version is installed, installd may refuse; delete the app first (back up its data before).")];
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:BSL(@"Install this IPA?") message:msg preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
	[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Install") style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		[self bs_showProgress:self.edits.count ? BSL(@"Installing with AppSync Unified…") : BSL(@"Installing with installd…")];
		[BSInstaller installIPAAtPath:i.path bundleId:i.bundleId status:nil completion:^(NSString *errorMessage) {
			[self bs_hideProgressThen:^{
				if (errorMessage) [self bs_showAlert:BSL(@"Installation failed") message:errorMessage];
				else [self bs_showAlert:BSL(@"Installation complete") message:BSLF(@"%@ was installed. You can open it from the home screen.", label)];
			}];
		}];
	}]];
	[self presentViewController:alert animated:YES completion:nil];
}

- (void)confirmDelete
{
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:BSL(@"Delete IPA?") message:self.info.fileName preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Cancel") style:UIAlertActionStyleCancel handler:nil]];
	[alert addAction:[UIAlertAction actionWithTitle:BSL(@"Delete") style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
		NSString *error = nil;
		if ([BSIPALibrary deleteIPA:self.info error:&error]) [self.navigationController popViewControllerAnimated:YES];
		else [self bs_showAlert:BSL(@"Couldn't delete") message:error];
	}]];
	[self presentViewController:alert animated:YES completion:nil];
}

@end
