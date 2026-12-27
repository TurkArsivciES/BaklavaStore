#import "BSCompat.h"
#import "BSMachO.h"
#import "BSLocalization.h"
#import <UIKit/UIKit.h>
#include <string.h>

typedef struct { const uint8_t *bytes; size_t length; } BSCompatBuffer;

static size_t BSCompatBufferRead(void *context, uint64_t offset, void *buffer, size_t length)
{
	BSCompatBuffer *b = context;
	if (offset >= b->length) return 0;
	size_t n = MIN(length, b->length - (size_t)offset);
	memcpy(buffer, b->bytes + offset, n);
	return n;
}

// "17.3.1" ile "15.0" gibi sürümleri karşılaştırır.
static NSComparisonResult BSCompareOS(NSString *a, NSString *b)
{
	return [a compare:b options:NSNumericSearch];
}

@implementation BSCompat

+ (NSString *)deviceOSVersion
{
	NSOperatingSystemVersion v = [NSProcessInfo processInfo].operatingSystemVersion;
	if (v.patchVersion > 0) return [NSString stringWithFormat:@"%ld.%ld.%ld", (long)v.majorVersion, (long)v.minorVersion, (long)v.patchVersion];
	return [NSString stringWithFormat:@"%ld.%ld", (long)v.majorVersion, (long)v.minorVersion];
}

+ (NSDictionary *)fieldsFromInfoPlist:(NSDictionary *)plist
{
	NSMutableDictionary *fields = [NSMutableDictionary dictionary];
	if (![plist isKindOfClass:[NSDictionary class]]) return fields;
	fields[@"compatChecked"] = @YES;

	id minOS = plist[@"MinimumOSVersion"];
	if ([minOS isKindOfClass:[NSNumber class]]) minOS = [minOS stringValue];
	if ([minOS isKindOfClass:[NSString class]] && [minOS length])
		fields[@"minOS"] = [minOS stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];

	// UIDeviceFamily: 1 = iPhone/iPod touch, 2 = iPad. Dizi, tek sayı ya da metin olabilir.
	// Hiç yoksa (çok eski uygulamalar) sadece iPhone uygulamasıdır.
	id family = plist[@"UIDeviceFamily"];
	NSMutableArray *families = [NSMutableArray array];
	NSArray *raw = [family isKindOfClass:[NSArray class]] ? family : (family ? @[family] : @[]);
	for (id f in raw) {
		NSInteger n = [f respondsToSelector:@selector(integerValue)] ? [f integerValue] : 0;
		if ((n == 1 || n == 2) && ![families containsObject:@(n)]) [families addObject:@(n)];
	}
	if (!families.count) [families addObject:@1];
	fields[@"families"] = families;

	// UIRequiredDeviceCapabilities: dizi ya da {yetenek: YES/NO} sözlüğü olabilir.
	id caps = plist[@"UIRequiredDeviceCapabilities"];
	BOOL requires64 = NO;
	if ([caps isKindOfClass:[NSArray class]]) {
		for (id c in caps) if ([c isKindOfClass:[NSString class]] && [c caseInsensitiveCompare:@"arm64"] == NSOrderedSame) requires64 = YES;
	} else if ([caps isKindOfClass:[NSDictionary class]]) {
		for (id key in caps) if ([key isKindOfClass:[NSString class]] && [key caseInsensitiveCompare:@"arm64"] == NSOrderedSame && [caps[key] boolValue]) requires64 = YES;
	}
	if (requires64) fields[@"requires64"] = @YES;
	// Gereken cihaz özelliklerinin tamamı (ayrıntı ekranında gösterilir): ör. arm64, metal, arkit
	NSMutableArray *capabilities = [NSMutableArray array];
	if ([caps isKindOfClass:[NSArray class]]) {
		for (id c in caps) if ([c isKindOfClass:[NSString class]]) [capabilities addObject:c];
	} else if ([caps isKindOfClass:[NSDictionary class]]) {
		for (id key in caps) if ([key isKindOfClass:[NSString class]] && [caps[key] boolValue]) [capabilities addObject:key];
	}
	fields[@"capabilities"] = capabilities;

	// Derleme bilgisi (sadece log için): DTXcode "0941" = Xcode 9.4.1. Kurulabilirliği belirlemez:
	// App Store uygulamalarını Apple kendi imzasıyla yeniden imzalar, belirleyici olan o imzadır.
	for (NSString *key in @[@"DTXcode", @"DTXcodeBuild", @"DTSDKName", @"DTSDKBuild", @"BuildMachineOSBuild"]) {
		id value = plist[key];
		if ([value isKindOfClass:[NSNumber class]]) value = [value stringValue];
		if ([value isKindOfClass:[NSString class]] && [value length]) fields[key] = value;
	}
	return fields;
}

+ (NSDictionary *)fieldsFromExecutablePrefix:(const uint8_t *)bytes length:(size_t)length
{
	if (!bytes || length < 32) return @{};
	BSCompatBuffer buffer = { bytes, length };
	BSMachOInfo info = BSMachOInspect(BSCompatBufferRead, &buffer);
	if (!info.valid || !(info.archs & (BSArch32BitMask | BSArchARM64 | BSArchARM64e))) return @{};
	NSMutableDictionary *out = [@{ @"archs": @(info.archs) } mutableCopy];
	if (info.minOS) { char v[16]; BSMachOVersionString(info.minOS, v, sizeof(v)); out[@"binaryMinOS"] = @(v); }
	if (info.encrypted >= 0) out[@"encrypted"] = @(info.encrypted == 1);
	return out;
}

+ (BSCompatLevel)evaluate:(NSDictionary *)info summary:(NSString **)summary reasons:(NSArray<NSString *> **)reasons
{
	if (summary) *summary = nil;
	if (reasons) *reasons = @[];
	if (![info[@"compatChecked"] boolValue]) return BSCompatUnknown;

	NSMutableArray *parts = [NSMutableArray array];      // "iOS 12.0+ · iPhone ve iPad · 64-bit"
	NSMutableArray *problems = [NSMutableArray array];   // çalışmamasının nedenleri
	NSMutableArray *notes = [NSMutableArray array];      // uyarılar
	NSString *device = [self deviceOSVersion];
	BOOL isPad = [UIDevice currentDevice].userInterfaceIdiom == UIUserInterfaceIdiomPad;

	NSString *minOS = info[@"minOS"];
	if (minOS.length) {
		[parts addObject:BSLF(@"iOS %@+", minOS)];
		if (BSCompareOS(device, minOS) == NSOrderedAscending)
			[problems addObject:BSLF(@"Needs iOS %@ or later. This device has iOS %@.", minOS, device)];
	}

	NSArray *families = info[@"families"];
	BOOL phone = [families containsObject:@1], pad = [families containsObject:@2];
	if (phone && pad) [parts addObject:BSL(@"iPhone & iPad")];
	else if (pad) [parts addObject:BSL(@"iPad only")];
	else if (phone) [parts addObject:(isPad ? BSL(@"iPhone · runs on iPad") : BSL(@"iPhone only"))];
	if (pad && !phone && !isPad) [problems addObject:BSL(@"This version is made only for iPad.")];
	if (phone && !pad && isPad) [notes addObject:BSL(@"iPhone app: it runs on iPad in iPhone (compatibility) mode.")];

	// 32/64-bit: önce çalıştırılabilir dosyanın kendisi, yoksa Info.plist'teki arm64 şartı.
	NSUInteger archs = [info[@"archs"] unsignedIntegerValue];
	BOOL has64 = (archs & (BSArchARM64 | BSArchARM64e)) != 0;
	BOOL has32 = (archs & BSArch32BitMask) != 0;
	// Mimari okunamadıysa tarih yeter: ilk 64-bit iPhone (5s) Eylül 2013'te çıktı,
	// ondan önce yayınlanan bir sürüm 64-bit olamaz.
	NSDate *date = [info[@"released"] isKindOfClass:[NSDate class]] ? info[@"released"] : info[@"uploaded"];
	if (!has64 && !has32 && ![info[@"requires64"] boolValue] && [date isKindOfClass:[NSDate class]] &&
	    [date timeIntervalSince1970] < 1378684800) {   // 9 Eylül 2013
		has32 = YES;
		archs = BSArchARMv7;
	}
	if (archs && has64) [parts addObject:BSL(@"64-bit")];
	else if (archs && has32) [parts addObject:BSL(@"32-bit")];
	else if ([info[@"requires64"] boolValue]) [parts addObject:BSL(@"64-bit")];
	if (archs && has32 && !has64 && BSCompareOS(device, @"11.0") != NSOrderedAscending)
		[problems addObject:BSL(@"This is a 32-bit version. 32-bit apps don't run on iOS 11 or later.")];

	// Kod imzası (okunduysa): iOS 15+ CodeDirectory >= 0x20400 ve yetkiler varsa DER kopyasını ister.
	// Okunmadıysa hiçbir şey söylenmez (tahmin yapılmaz).
	if ([info[@"sigChecked"] boolValue] && BSCompareOS(device, @"15.0") != NSOrderedAscending) {
		if ([info[@"sigModern"] boolValue]) {
			[parts addObject:BSL(@"Signature OK")];
		} else {
			unsigned version = [info[@"sigCDVersion"] unsignedIntValue];
			BOOL oldDirectory = version < 0x20400;
			[parts addObject:BSL(@"Old signature")];
			[problems addObject:oldDirectory
				? BSLF(@"This version's code signature is in an old format (CodeDirectory v=%x, iOS 15 needs at least 20400). iOS 15 and later refuse to install it (\"The code signature version is no longer supported\", 0xe8008029), both directly and via the App Store.", version)
				: BSL(@"This version's code signature has no DER entitlements, which iOS 15 requires. iOS 15 and later refuse to install it (\"The code signature version is no longer supported\", 0xe8008029), both directly and via the App Store.")];
		}
	}

	BSCompatLevel level = problems.count ? BSCompatNo : (notes.count ? BSCompatWarning : BSCompatOK);
	NSString *verdict = level == BSCompatNo ? BSL(@"Not compatible") : BSL(@"Compatible");
	[parts insertObject:verdict atIndex:0];
	if (summary) *summary = [parts componentsJoinedByString:@" · "];
	if (reasons) *reasons = [problems arrayByAddingObjectsFromArray:notes];
	return level;
}

@end
