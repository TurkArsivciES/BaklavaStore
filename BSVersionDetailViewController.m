#import "BSVersionDetailViewController.h"
#import "BSCompat.h"
#import "BSMachO.h"
#import "BSLocalization.h"
#import "BSAppStoreHistory.h"
#import "BSBackup.h"
#import "BSPurchases.h"
#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, BSDetailSection) {
	BSDetailSectionSummary = 0,
	BSDetailSectionNotes,
	BSDetailSectionVersion,
	BSDetailSectionCompat,
	BSDetailSectionSignature,
	BSDetailSectionBuild,
	BSDetailSectionAccess,
	BSDetailSectionLanguages,
	BSDetailSectionActions,
	BSDetailSectionCount
};

// Bir diziyi kısaltarak birleştirir: en çok max öğe, sonra "ve N tane daha".
static NSString *BSJoinCapped(NSArray *items, NSUInteger max)
{
	if (!items.count) return nil;
	if (items.count <= max) return [items componentsJoinedByString:@"\n"];
	NSArray *head = [items subarrayWithRange:NSMakeRange(0, max)];
	return [NSString stringWithFormat:@"%@\n+ %lu %@", [head componentsJoinedByString:@"\n"], (unsigned long)(items.count - max), BSL(@"more")];
}

@interface BSVersionDetailViewController ()
@property (nonatomic, copy) NSDictionary *version;
@property (nonatomic, copy) NSDictionary *appInfo;
@property (nonatomic, copy) NSDictionary *info;
@property (nonatomic, assign) BOOL checking;
// Bölüm başına satırlar: @{title, value, unknown, color, action}
@property (nonatomic, copy) NSArray<NSArray<NSDictionary *> *> *rows;
@end

@implementation BSVersionDetailViewController

- (instancetype)initWithVersion:(NSDictionary *)version appInfo:(NSDictionary *)appInfo
{
	if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {
		_version = [version copy];
		_appInfo = [appInfo copy];
	}
	return self;
}

- (void)viewDidLoad
{
	[super viewDidLoad];
	[self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"Cell"];
	self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeNever;
}

- (void)viewWillAppear:(BOOL)animated
{
	[super viewWillAppear:animated];
	[self rebuild];
}

#pragma mark - Biçimlendirme

static NSString *BSText(id value) { return value ? [NSString stringWithFormat:@"%@", value] : nil; }

- (NSString *)dateText:(NSDate *)date
{
	return BSDateText(date);
}

- (NSString *)familiesText:(NSArray *)families
{
	if (!families.count) return nil;
	BOOL phone = [families containsObject:@1], pad = [families containsObject:@2];
	if (phone && pad) return BSL(@"iPhone & iPad");
	return pad ? BSL(@"iPad only") : BSL(@"iPhone only");
}

- (NSString *)archsText:(NSDictionary *)info
{
	NSUInteger archs = [info[@"archs"] unsignedIntegerValue];
	NSMutableArray *names = [NSMutableArray array];
	if (archs & BSArchARMv6) [names addObject:@"armv6"];
	if (archs & BSArchARMv7) [names addObject:@"armv7"];
	if (archs & BSArchARMv7s) [names addObject:@"armv7s"];
	if (archs & BSArchARM64) [names addObject:@"arm64"];
	if (archs & BSArchARM64e) [names addObject:@"arm64e"];
	if (!names.count) return [info[@"requires64"] boolValue] ? BSL(@"64-bit (from the app's requirements)") : nil;
	BOOL has64 = (archs & (BSArchARM64 | BSArchARM64e)) != 0, has32 = (archs & BSArch32BitMask) != 0;
	NSString *kind = has64 && has32 ? BSL(@"32 and 64-bit") : (has64 ? BSL(@"64-bit") : BSL(@"32-bit"));
	return [NSString stringWithFormat:@"%@ (%@)", kind, [names componentsJoinedByString:@", "]];
}

- (NSString *)capabilityName:(NSString *)key
{
	NSDictionary *names = @{
		@"arm64": BSL(@"64-bit processor"), @"armv7": BSL(@"ARMv7 processor"), @"armv6": BSL(@"ARMv6 processor"),
		@"metal": @"Metal", @"arkit": @"ARKit", @"opengles-1": @"OpenGL ES 1", @"opengles-2": @"OpenGL ES 2", @"opengles-3": @"OpenGL ES 3",
		@"gamekit": @"Game Center", @"telephony": BSL(@"Phone calls"), @"gps": @"GPS", @"location-services": BSL(@"Location"),
		@"still-camera": BSL(@"Camera"), @"front-facing-camera": BSL(@"Front camera"), @"camera-flash": BSL(@"Camera flash"),
		@"microphone": BSL(@"Microphone"), @"wifi": @"Wi-Fi", @"accelerometer": BSL(@"Accelerometer"), @"gyroscope": BSL(@"Gyroscope"),
		@"magnetometer": BSL(@"Compass"), @"bluetooth-le": @"Bluetooth LE", @"nfc": @"NFC", @"peer-peer": BSL(@"Peer-to-peer connection"),
		@"healthkit": @"HealthKit", @"sms": @"SMS",
		@"iphone-ipad-minimum-performance-a12": BSL(@"A12 chip or newer"),
	};
	NSString *name = names[key.lowercaseString];
	return name ? [NSString stringWithFormat:@"%@ (%@)", name, key] : key;
}

// Bu cihazın kesinlikle sağlamadığı bir özellik mi? Sadece emin olduklarımızı işaretleriz;
// bilemediklerimizi işaretlemeyiz (yanlış güven vermemek için).
- (BOOL)deviceLacksCapability:(NSString *)key
{
	NSString *k = key.lowercaseString;
	BOOL isPad = [UIDevice currentDevice].userInterfaceIdiom == UIUserInterfaceIdiomPad;
	// iPad'de hücresel sesli arama / SMS yok
	if ([k isEqualToString:@"telephony"] || [k isEqualToString:@"sms"]) return isPad;
	// Not: armv6/armv7/armv7s yeteneği modern cihazlarda karşılanmış sayılır; 32-bit-only
	// durumunu zaten Mimari satırı doğru yakalıyor, o yüzden burada işaretlemiyoruz.
	return NO;   // diğerlerini güvenilir şekilde bilemeyiz
}

- (NSString *)languageName:(NSString *)code
{
	NSLocale *locale = [NSLocale localeWithLocaleIdentifier:[BSLocalization currentLanguage]];
	NSString *normalized = [code stringByReplacingOccurrencesOfString:@"_" withString:@"-"];
	NSString *name = [locale displayNameForKey:NSLocaleIdentifier value:normalized];
	return name.length ? name : code;
}

// "1430" -> "14.3", "0941" -> "9.4.1"
static NSString *BSXcodeName(NSString *dt)
{
	NSInteger n = dt.integerValue;
	if (n <= 0) return dt;
	NSInteger major = n / 100, minor = (n / 10) % 10, patch = n % 10;
	return patch ? [NSString stringWithFormat:@"%ld.%ld.%ld", (long)major, (long)minor, (long)patch] : [NSString stringWithFormat:@"%ld.%ld", (long)major, (long)minor];
}

static NSDictionary *BSRow(NSString *title, NSString *value)
{
	if (value.length) return @{@"title": title, @"value": value};
	return @{@"title": title, @"value": BSL(@"Unknown"), @"unknown": @YES};
}

#pragma mark - Satırlar

- (void)rebuild
{
	self.info = self.infoProvider ? self.infoProvider() : @{};
	NSDictionary *info = self.info;
	NSString *name = BSText(info[@"version"]) ?: BSText(self.version[@"bundle_version"]);
	if ([name isEqualToString:@"?"]) name = nil;
	self.title = name ? BSLF(@"Version %@", name) : BSL(@"Version details");

	NSMutableArray *sections = [NSMutableArray array];
	for (NSInteger i = 0; i < BSDetailSectionCount; i++) [sections addObject:[NSMutableArray array]];

	// Özet: tek cümlelik sonuç ve nedenleri
	NSString *summary = nil;
	NSArray *reasons = nil;
	BSCompatLevel level = [BSCompat evaluate:info summary:&summary reasons:&reasons];
	NSString *verdict = level == BSCompatNo ? BSL(@"Won't work on this device")
	                  : level == BSCompatWarning ? BSL(@"Works on this device, with a note")
	                  : level == BSCompatOK ? BSL(@"Works on this device")
	                  : BSL(@"Compatibility not known yet");
	UIColor *color = level == BSCompatNo ? [UIColor systemRedColor] : level == BSCompatWarning ? [UIColor systemOrangeColor] : level == BSCompatOK ? [UIColor systemGreenColor] : [UIColor secondaryLabelColor];
	NSString *detail = reasons.count ? [reasons componentsJoinedByString:@"\n\n"] : (level == BSCompatUnknown ? BSL(@"This version's information hasn't been read yet. Go back and let the list load it, or pull down to try again.") : summary);
	[sections[BSDetailSectionSummary] addObject:@{@"title": verdict, @"value": detail ?: @"", @"color": color, @"summary": @YES}];

	// App Store'daki yenilikler notu (uygulama sayfasında geçmiş yüklendiyse)
	long long appId = [self.appInfo[@"appId"] respondsToSelector:@selector(longLongValue)] ? [self.appInfo[@"appId"] longLongValue] : 0;
	for (NSDictionary *e in [BSAppStoreHistory cachedHistoryForAppId:appId]) {
		if (![BSAppStoreHistory version:e[@"version"] matches:name]) continue;
		NSString *when = e[@"date"] ? BSLF(@"App Store: %@", [self dateText:e[@"date"]]) : BSL(@"App Store");
		[sections[BSDetailSectionNotes] addObject:@{@"title": when, @"value": [e[@"notes"] length] ? e[@"notes"] : BSL(@"No notes for this version."), @"notes": @YES}];
		break;
	}

	// Sürüm
	NSMutableArray *version = sections[BSDetailSectionVersion];
	[version addObject:BSRow(BSL(@"Version"), name)];
	if (BSText(info[@"displayName"])) [version addObject:BSRow(BSL(@"Display name"), BSText(info[@"displayName"]))];
	[version addObject:BSRow(BSL(@"Build"), BSText(info[@"build"]))];
	NSDate *date = [info[@"released"] isKindOfClass:[NSDate class]] ? info[@"released"] : ([info[@"uploaded"] isKindOfClass:[NSDate class]] ? info[@"uploaded"] : nil);
	NSString *dateText = date ? BSDateTimeText(date) : nil;
	if (dateText && ![info[@"dateSource"] isEqual:@"infoplist"]) dateText = [dateText stringByAppendingFormat:@" (%@)", BSL(@"approximate")];
	[version addObject:BSRow(BSL(@"Date"), dateText)];
	long long size = [info[@"size"] longLongValue];
	[version addObject:BSRow(BSL(@"Size"), size > 0 ? [NSByteCountFormatter stringFromByteCount:size countStyle:NSByteCountFormatterCountStyleFile] : nil)];
	[version addObject:BSRow(BSL(@"Version ID"), BSText(self.version[@"external_identifier"]))];
	long long appIdNum = [self.appInfo[@"appId"] respondsToSelector:@selector(longLongValue)] ? [self.appInfo[@"appId"] longLongValue] : 0;
	if (appIdNum > 0) [version addObject:BSRow(BSL(@"App ID"), [NSString stringWithFormat:@"%lld", appIdNum])];
	NSString *bundleId = BSText(self.appInfo[@"bundleId"]) ?: BSText(info[@"bundleId"]);
	if (bundleId.length) [version addObject:BSRow(@"Bundle ID", bundleId)];

	// Kurulu sürüm ve sahiplik durumu (sürüm düşürürken nerede olduğunu gösterir)
	if (bundleId.length && [BSBackup isInstalled:bundleId]) {
		NSString *installed = [BSBackup installedVersionForBundleId:bundleId];
		NSString *state;
		if (installed.length && name.length) {
			NSComparisonResult cmp = [name compare:installed options:NSNumericSearch];
			state = cmp == NSOrderedSame ? BSLF(@"%@ · this version is installed", installed)
			      : cmp == NSOrderedAscending ? BSLF(@"%@ installed (newer) — choosing this is a downgrade", installed)
			      : BSLF(@"%@ installed (older) — choosing this is an upgrade", installed);
		} else {
			state = installed.length ? installed : BSL(@"installed");
		}
		[version addObject:BSRow(BSL(@"Installed version"), state)];
	}
	NSSet *owned = [BSPurchases cachedAppIds];
	if (owned && appIdNum > 0)
		[version addObject:BSRow(BSL(@"In your purchases"), [owned containsObject:@(appIdNum)] ? BSL(@"Yes") : BSL(@"Not in the list"))];

	// Uyumluluk
	NSMutableArray *compat = sections[BSDetailSectionCompat];
	NSString *minOS = info[@"minOS"];
	[compat addObject:BSRow(BSL(@"Minimum iOS"), minOS.length ? [NSString stringWithFormat:@"iOS %@ · %@", minOS, BSLF(@"this device: iOS %@", [BSCompat deviceOSVersion])] : nil)];
	// Derlendiği iOS: asıl dosyanın LC_BUILD_VERSION değeri (Info.plist'ten bağımsız). Okunduysa göster.
	NSString *binaryMinOS = BSText(info[@"binaryMinOS"]);
	if (binaryMinOS.length && ![binaryMinOS isEqualToString:minOS ?: @""]) {
		NSString *device = [BSCompat deviceOSVersion];
		BOOL tooNew = [binaryMinOS compare:device options:NSNumericSearch] == NSOrderedDescending;
		NSMutableDictionary *r = [BSRow(BSL(@"Built for iOS"), [NSString stringWithFormat:@"iOS %@", binaryMinOS]) mutableCopy];
		if (tooNew) {
			r[@"value"] = BSLF(@"iOS %@ — higher than this device (iOS %@); it most likely won't open", binaryMinOS, device);
			r[@"color"] = [UIColor systemOrangeColor];
		}
		[compat addObject:r];
	}
	[compat addObject:BSRow(BSL(@"Devices"), [self familiesText:info[@"families"]])];
	[compat addObject:BSRow(BSL(@"Architecture"), [self archsText:info])];
	if (info[@"encrypted"] != nil)
		[compat addObject:BSRow(BSL(@"App Store encryption"), [info[@"encrypted"] boolValue] ? BSL(@"Encrypted (FairPlay) — can't be re-signed without decrypting") : BSL(@"Not encrypted"))];
	NSArray *capabilities = [info[@"capabilities"] isKindOfClass:[NSArray class]] ? info[@"capabilities"] : nil;
	NSMutableArray *capabilityNames = [NSMutableArray array];
	BOOL anyMissing = NO;
	for (NSString *c in capabilities) {
		if ([self deviceLacksCapability:c]) { [capabilityNames addObject:[NSString stringWithFormat:@"%@ — %@", [self capabilityName:c], BSL(@"not on this device")]]; anyMissing = YES; }
		else [capabilityNames addObject:[self capabilityName:c]];
	}
	NSMutableDictionary *capRow = [BSRow(BSL(@"Required features"), capabilities ? (capabilityNames.count ? [capabilityNames componentsJoinedByString:@"\n"] : BSL(@"None")) : nil) mutableCopy];
	if (anyMissing) capRow[@"color"] = [UIColor systemOrangeColor];
	[compat addObject:capRow];

	// Kod imzası
	NSMutableArray *signature = sections[BSDetailSectionSignature];
	BOOL checked = [info[@"sigChecked"] boolValue];
	NSString *status = self.checking ? BSL(@"Checking…")
	                 : checked ? ([info[@"sigModern"] boolValue] ? BSL(@"OK: iOS 15 and later accept it") : BSL(@"Old: iOS 15 and later refuse it"))
	                 : ([info[@"sigTried"] boolValue] ? BSL(@"Couldn't be read quickly") : BSL(@"Not checked yet"));
	NSMutableDictionary *statusRow = [@{@"title": BSL(@"Status"), @"value": status} mutableCopy];
	if (checked) statusRow[@"color"] = [info[@"sigModern"] boolValue] ? [UIColor systemGreenColor] : [UIColor systemRedColor];
	[signature addObject:statusRow];
	if (checked) {
		unsigned v = [info[@"sigCDVersion"] unsignedIntValue];
		[signature addObject:BSRow(@"CodeDirectory", [NSString stringWithFormat:@"v=%x · %@", v, v >= 0x20400 ? BSL(@"new enough (20400 or later)") : BSL(@"too old (iOS 15 needs 20400)")])];
		[signature addObject:BSRow(BSL(@"Entitlements"), [info[@"sigEntitlements"] boolValue] ? BSL(@"Yes") : BSL(@"No"))];
		[signature addObject:BSRow(BSL(@"DER entitlements"), [info[@"sigDER"] boolValue] ? BSL(@"Yes") : ([info[@"sigEntitlements"] boolValue] ? BSL(@"No (iOS 15 requires them)") : BSL(@"Not needed")))];
	}
	if (self.onCheckSignature && !self.checking)
		[signature addObject:@{@"title": checked ? BSL(@"Check the code signature again") : BSL(@"Check the code signature"), @"action": @"signature"}];

	// Derleme
	NSMutableArray *build = sections[BSDetailSectionBuild];
	NSString *xcode = BSText(info[@"DTXcode"]);
	[build addObject:BSRow(@"Xcode", xcode ? [NSString stringWithFormat:@"%@%@", BSXcodeName(xcode), info[@"DTXcodeBuild"] ? [NSString stringWithFormat:@" (%@)", info[@"DTXcodeBuild"]] : @""] : nil)];
	[build addObject:BSRow(@"SDK", BSText(info[@"DTSDKName"]))];
	[build addObject:BSRow(BSL(@"Build machine"), BSText(info[@"BuildMachineOSBuild"]) ? [@"macOS " stringByAppendingString:BSText(info[@"BuildMachineOSBuild"])] : nil)];
	NSString *plat = BSText(info[@"platformVersion"]);
	if (plat.length) [build addObject:BSRow(BSL(@"Platform"), [NSString stringWithFormat:@"iOS %@%@", plat, BSText(info[@"platformBuild"]) ? [NSString stringWithFormat:@" (%@)", info[@"platformBuild"]] : @""])];
	if (BSText(info[@"compiler"])) [build addObject:BSRow(@"Compiler", BSText(info[@"compiler"]))];
	if (BSText(info[@"executable"])) [build addObject:BSRow(BSL(@"Executable"), BSText(info[@"executable"]))];
	if (BSText(info[@"category"])) [build addObject:BSRow(BSL(@"Category"), BSText(info[@"category"]))];
	if (BSText(info[@"region"])) [build addObject:BSRow(BSL(@"Base language"), BSText(info[@"region"]))];
	NSArray *orientations = [info[@"orientations"] isKindOfClass:[NSArray class]] ? info[@"orientations"] : nil;
	if (orientations.count) [build addObject:BSRow(BSL(@"Orientations"), [orientations componentsJoinedByString:@", "])];
	NSArray *fonts = [info[@"fonts"] isKindOfClass:[NSArray class]] ? info[@"fonts"] : nil;
	if (fonts.count) [build addObject:BSRow(BSLF(@"Custom fonts (%lu)", (unsigned long)fonts.count), BSJoinCapped(fonts, 10))];

	// İzinler ve erişim
	NSMutableArray *access = sections[BSDetailSectionAccess];
	NSArray *privacy = [info[@"privacy"] isKindOfClass:[NSArray class]] ? info[@"privacy"] : nil;
	if (privacy.count) [access addObject:BSRow(BSLF(@"Privacy access requested (%lu)", (unsigned long)privacy.count), BSJoinCapped(privacy, 20))];
	NSArray *bgModes = [info[@"backgroundModes"] isKindOfClass:[NSArray class]] ? info[@"backgroundModes"] : nil;
	if (bgModes.count) [access addObject:BSRow(BSL(@"Background modes"), [bgModes componentsJoinedByString:@"\n"])];
	NSArray *urlSchemes = [info[@"urlSchemes"] isKindOfClass:[NSArray class]] ? info[@"urlSchemes"] : nil;
	if (urlSchemes.count) [access addObject:BSRow(BSLF(@"Registers URL schemes (%lu)", (unsigned long)urlSchemes.count), BSJoinCapped(urlSchemes, 20))];
	NSArray *queried = [info[@"queriedSchemes"] isKindOfClass:[NSArray class]] ? info[@"queriedSchemes"] : nil;
	if (queried.count) [access addObject:BSRow(BSLF(@"Can open other apps (%lu)", (unsigned long)queried.count), BSJoinCapped(queried, 20))];
	if ([info[@"atsArbitrary"] boolValue]) [access addObject:BSRow(BSL(@"Insecure HTTP allowed"), BSL(@"Yes (ATS arbitrary loads)"))];
	if ([info[@"fileSharing"] boolValue]) [access addObject:BSRow(BSL(@"Files app sharing"), BSL(@"Yes"))];
	if (info[@"nonExemptEncryption"] != nil) [access addObject:BSRow(BSL(@"Uses non-exempt encryption"), [info[@"nonExemptEncryption"] boolValue] ? BSL(@"Yes") : BSL(@"No"))];

	// Diller
	NSArray *languages = [info[@"languages"] isKindOfClass:[NSArray class]] ? info[@"languages"] : nil;
	NSMutableArray *languageNames = [NSMutableArray array];
	for (NSString *code in languages) [languageNames addObject:[self languageName:code]];
	[languageNames sortUsingSelector:@selector(localizedCaseInsensitiveCompare:)];
	[sections[BSDetailSectionLanguages] addObject:BSRow(languages ? BSLF(@"%lu languages", (unsigned long)languages.count) : BSL(@"Languages"),
	                                                    languages ? [languageNames componentsJoinedByString:@", "] : nil)];

	// İşlemler
	NSMutableArray *actions = sections[BSDetailSectionActions];
	if (self.onChoose) [actions addObject:@{@"title": BSL(@"Choose this version"), @"action": @"choose"}];
	if (self.onCopyLink) [actions addObject:@{@"title": BSL(@"Copy download link"), @"action": @"link"}];
	[actions addObject:@{@"title": BSL(@"Copy version ID"), @"action": @"id"}];

	self.rows = sections;
	[self.tableView reloadData];
}

#pragma mark - Tablo

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
	return self.rows.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
	return self.rows[section].count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
	switch (section) {
		case BSDetailSectionVersion: return BSL(@"Version");
		case BSDetailSectionNotes: return [self.rows[section] count] ? BSL(@"What's New") : nil;
		case BSDetailSectionCompat: return BSL(@"Compatibility");
		case BSDetailSectionSignature: return BSL(@"Code signature");
		case BSDetailSectionBuild: return BSL(@"Built with");
		case BSDetailSectionAccess: return [self.rows[section] count] ? BSL(@"Permissions & access") : nil;
		case BSDetailSectionLanguages: return BSL(@"Languages");
		default: return nil;
	}
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
	switch (section) {
		case BSDetailSectionVersion: return BSL(@"The date comes from the version's own Info.plist (the same way ipatool reads it). \"Approximate\" means it was taken from when the package was uploaded to Apple's servers.");
		case BSDetailSectionCompat: return BSL(@"Read from this version's own IPA on Apple's servers. Built for iOS shows the executable's own minimum, apart from Info.plist. Required features are what the app asks the device to have; only the ones this device certainly lacks are flagged, the rest aren't individually checked.");
		case BSDetailSectionSignature: return BSL(@"Since iOS 15, the system only installs apps whose code signature is in the new format (CodeDirectory 20400 or later, with DER entitlements). Old App Store versions keep the signature Apple gave them back then, so some can't be installed on this device in any way.");
		case BSDetailSectionBuild: return BSL(@"Only for information: what the developer built this version with. It doesn't decide whether it installs.");
		case BSDetailSectionAccess: return [self.rows[section] count] ? BSL(@"What the app declares it may access. Shown from Info.plist; it doesn't mean the app is using these right now.") : nil;
		default: return nil;
	}
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
	UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Cell" forIndexPath:indexPath];
	NSDictionary *row = self.rows[indexPath.section][indexPath.row];
	UIListContentConfiguration *content;
	cell.selectionStyle = UITableViewCellSelectionStyleNone;
	cell.accessoryType = UITableViewCellAccessoryNone;
	if (row[@"action"]) {
		content = [UIListContentConfiguration cellConfiguration];
		content.text = row[@"title"];
		content.textProperties.color = [UIColor systemBlueColor];
		if ([row[@"action"] isEqual:@"choose"]) content.textProperties.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
		cell.selectionStyle = UITableViewCellSelectionStyleDefault;
	} else if (row[@"notes"]) {
		content = [UIListContentConfiguration subtitleCellConfiguration];
		content.text = row[@"title"];
		content.textProperties.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
		content.textProperties.color = [UIColor secondaryLabelColor];
		content.secondaryText = row[@"value"];
		content.secondaryTextProperties.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
		content.secondaryTextProperties.color = [UIColor labelColor];
		content.textToSecondaryTextVerticalPadding = 6;
	} else if (row[@"summary"]) {
		content = [UIListContentConfiguration subtitleCellConfiguration];
		content.text = row[@"title"];
		content.textProperties.font = [UIFont systemFontOfSize:20 weight:UIFontWeightBold];
		content.textProperties.color = row[@"color"];
		content.secondaryText = row[@"value"];
		content.secondaryTextProperties.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
		content.secondaryTextProperties.color = [UIColor secondaryLabelColor];
		content.textToSecondaryTextVerticalPadding = 6;
	} else {
		// Uzun değerler (özellikler, diller) alt alta: başlık üstte, değer altta.
		NSString *value = row[@"value"];
		BOOL longValue = value.length > 28 || [value containsString:@"\n"];
		content = longValue ? [UIListContentConfiguration subtitleCellConfiguration] : [UIListContentConfiguration valueCellConfiguration];
		content.text = row[@"title"];
		content.secondaryText = value;
		if (longValue) {
			content.textProperties.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
			content.textProperties.color = [UIColor secondaryLabelColor];
			content.secondaryTextProperties.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
			content.secondaryTextProperties.color = [UIColor labelColor];
		}
		if ([row[@"unknown"] boolValue]) content.secondaryTextProperties.color = [UIColor tertiaryLabelColor];
		if (row[@"color"]) content.secondaryTextProperties.color = row[@"color"];
	}
	cell.contentConfiguration = content;
	return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
	[tableView deselectRowAtIndexPath:indexPath animated:YES];
	NSString *action = self.rows[indexPath.section][indexPath.row][@"action"];
	if ([action isEqual:@"choose"]) {
		if (self.onChoose) self.onChoose();
	} else if ([action isEqual:@"link"]) {
		if (self.onCopyLink) self.onCopyLink();
	} else if ([action isEqual:@"id"]) {
		[UIPasteboard generalPasteboard].string = BSText(self.version[@"external_identifier"]) ?: @"";
		[[[UINotificationFeedbackGenerator alloc] init] notificationOccurred:UINotificationFeedbackTypeSuccess];
	} else if ([action isEqual:@"signature"] && self.onCheckSignature) {
		self.checking = YES;
		[self rebuild];
		__weak typeof(self) weakSelf = self;
		self.onCheckSignature(^{
			weakSelf.checking = NO;
			[weakSelf rebuild];
		});
	}
}

// Satırdaki değeri basılı tutup kopyalama
- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath point:(CGPoint)point
{
	NSDictionary *row = self.rows[indexPath.section][indexPath.row];
	if (row[@"action"] || [row[@"unknown"] boolValue]) return nil;
	NSString *text = row[@"summary"] ? [NSString stringWithFormat:@"%@\n%@", row[@"title"], row[@"value"]] : [NSString stringWithFormat:@"%@: %@", row[@"title"], row[@"value"]];
	return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray<UIMenuElement *> *suggested) {
		return [UIMenu menuWithTitle:@"" children:@[[UIAction actionWithTitle:BSL(@"Copy") image:[UIImage systemImageNamed:@"doc.on.doc"] identifier:nil handler:^(UIAction *a) {
			[UIPasteboard generalPasteboard].string = text;
		}]]];
	}];
}

@end
