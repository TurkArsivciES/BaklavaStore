#import "BSInstaller.h"
#import "BSPrivate.h"
#import "BSLocalization.h"
#import "BSiTunesVersions.h"
#import "BSIPALibrary.h"
#import <dlfcn.h>

// MobileInstallation.framework: installd ile doğrudan konuşan eski C arayüzü (lsd aracı olmadan).
// int MobileInstallationInstall(CFStringRef path, CFDictionaryRef options, callback, void *context); 0 = başarılı
typedef void (*BSMICallback)(CFDictionaryRef status, void *context);
typedef int (*BSMIInstallFunction)(CFStringRef path, CFDictionaryRef options, BSMICallback callback, void *context);

static void (^BSMIProgressBlock)(NSDictionary *status);

static void BSMIStatusCallback(CFDictionaryRef status, void *context)
{
	NSDictionary *dict = (__bridge NSDictionary *)status;
	void (^block)(NSDictionary *) = BSMIProgressBlock;
	if (block && dict) block(dict);
}

static BSMIInstallFunction BSMIFunction(const char *name)
{
	static void *handle;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		handle = dlopen("/System/Library/PrivateFrameworks/MobileInstallation.framework/MobileInstallation", RTLD_NOW);
	});
	return handle ? (BSMIInstallFunction)dlsym(handle, name) : NULL;
}

@implementation BSInstaller

// installd'ye doğrudan istek. Başarılıysa nil, değilse hata metni.
+ (NSString *)installDirectlyAtPath:(NSString *)path options:(NSDictionary *)options report:(void (^)(NSString *))report
{
	NSString *problem = nil;
	for (NSString *name in @[@"MobileInstallationInstallForLaunchServices", @"MobileInstallationInstall"]) {
		BSMIInstallFunction install = BSMIFunction(name.UTF8String);
		if (!install) { [BSiTunesVersions log:@"installd (doğrudan): %@ bulunamadı", name]; continue; }
		__block NSInteger lastPercent = -1;
		@synchronized (self) {
			BSMIProgressBlock = ^(NSDictionary *status) {
				NSInteger percent = [status[@"PercentComplete"] integerValue];
				if (percent == lastPercent) return;
				lastPercent = percent;
				[BSiTunesVersions log:@"installd (doğrudan): %%%ld %@", (long)percent, status[@"Status"] ?: @""];
				report(BSLF(@"Installing with installd… %ld%%", (long)percent));
			};
			int result = install((__bridge CFStringRef)path, (__bridge CFDictionaryRef)options, BSMIStatusCallback, NULL);
			BSMIProgressBlock = nil;
			[BSiTunesVersions log:@"installd (doğrudan): %@ sonucu %d", name, result];
			if (result == 0) return nil;
			problem = BSLF(@"installd returned error %d.", result);
		}
	}
	return problem ?: BSL(@"installd can't be used on this iOS version.");
}

// installd'nin hata metinlerinden kullanıcıya anlaşılır bir açıklama
+ (NSString *)explain:(NSError *)error
{
	NSString *text = [NSString stringWithFormat:@"%@ %@", error.localizedDescription ?: @"", error.userInfo[NSUnderlyingErrorKey] ?: @""];
	NSString *lower = text.lowercaseString;
	// 0xe8008029: eski kod imzası (CodeDirectory < 0x20400 ya da DER yetkiler yok). iOS 15+ bu sürümü
	// App Store yolunda da kurmuyor; yeniden imzalamak FairPlay lisansını bozar.
	if ([lower containsString:@"0xe8008029"] || [lower containsString:@"signature version is no longer supported"])
		return BSL(@"This version has an old code signature. iOS 15 and later don't install it, not even via the App Store, and re-signing would break its license. Try a newer version; in the version list, \"Check the code signature\" shows which ones work.");
	if ([lower containsString:@"minimumosversion"] || [lower containsString:@"requires a newer"] || [lower containsString:@"min os"])
		return BSL(@"This version needs a newer iOS than this device has.");
	if ([lower containsString:@"32-bit"] || [lower containsString:@"architecture"] || [lower containsString:@"incompatible"])
		return BSL(@"This version doesn't run on this device (probably 32-bit).");
	if ([lower containsString:@"downgrade"])
		return BSL(@"installd refused to install an older version over the newer one. Delete the app first (back up its data before), then install again.");
	if ([lower containsString:@"extract"])
		return BSL(@"installd couldn't unpack the IPA; the file may be damaged or incomplete. Delete it from the Library and download it again (or save the edited copy again).");
	if ([lower containsString:@"space"] || [lower containsString:@"disk"])
		return BSL(@"There isn't enough free space on the device.");
	if ([lower containsString:@"sinf"] || [lower containsString:@"fairplay"] || [lower containsString:@"license"])
		return BSL(@"The IPA's license data is missing or invalid. Download it again with BaklavaStore.");
	return nil;
}

static NSString *const kBSDefaultInstallMethod = @"BSDefaultInstallMethod";
static NSString *const kBSSafeDowngrade = @"BSSafeDowngrade";

+ (BOOL)safeDowngrade
{
	id value = [[NSUserDefaults standardUserDefaults] objectForKey:kBSSafeDowngrade];
	return value ? [value boolValue] : YES;
}

+ (void)setSafeDowngrade:(BOOL)on
{
	[[NSUserDefaults standardUserDefaults] setBool:on forKey:kBSSafeDowngrade];
}

+ (BOOL)isDowngradeRefusal:(NSString *)errorMessage
{
	if (!errorMessage.length) return NO;
	NSString *friendly = BSL(@"installd refused to install an older version over the newer one. Delete the app first (back up its data before), then install again.");
	return [errorMessage containsString:friendly] || [errorMessage.lowercaseString containsString:@"downgrade"];
}

+ (BSInstallMethod)defaultMethod
{
	id value = [[NSUserDefaults standardUserDefaults] objectForKey:kBSDefaultInstallMethod];
	return value ? (BSInstallMethod)[value integerValue] : BSInstallMethodAsk;
}

+ (void)setDefaultMethod:(BSInstallMethod)method
{
	[[NSUserDefaults standardUserDefaults] setInteger:method forKey:kBSDefaultInstallMethod];
}

+ (NSString *)titleForMethod:(BSInstallMethod)method
{
	switch (method) {
		case BSInstallMethodAppStore: return BSL(@"App Store");
		case BSInstallMethodInstalld: return BSL(@"installd (IPA)");
		case BSInstallMethodAppSync: return @"AppSync Unified";
		default: return BSL(@"Ask every time");
	}
}

+ (void)installIPAAtPath:(NSString *)path bundleId:(NSString *)bundleId status:(void (^)(NSString *))status completion:(void (^)(NSString *))completion
{
	void (^report)(NSString *) = ^(NSString *s) { if (status) dispatch_async(dispatch_get_main_queue(), ^{ status(s); }); };
	void (^finish)(NSString *) = ^(NSString *e) { dispatch_async(dispatch_get_main_queue(), ^{ completion(e); }); };

	if (![[NSFileManager defaultManager] fileExistsAtPath:path]) { finish(BSL(@"The IPA file couldn't be found.")); return; }
	if (!bundleId.length) {
		// Paket kimliği verilmediyse IPA'nın kendisinden okunur.
		BSIPAInfo *info = [BSIPALibrary infoForPath:path];
		bundleId = info.bundleId;
	}
	if (!bundleId.length) { finish(BSL(@"The app's bundle ID couldn't be read from the IPA.")); return; }

	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		LSApplicationWorkspace *workspace = [NSClassFromString(@"LSApplicationWorkspace") defaultWorkspace];
		// PackageType = Customer: App Store kurulumu gibi davranılır, FairPlay lisansı (sinf) korunur.
		NSDictionary *options = @{@"CFBundleIdentifier": bundleId, @"PackageType": @"Customer"};
		if (![workspace respondsToSelector:@selector(installApplication:withOptions:error:)]) {
			NSString *directProblem = [self installDirectlyAtPath:path options:options report:report];
			finish(directProblem);
			return;
		}
		[BSiTunesVersions log:@"--- installd kurulumu: %@ (%@)", path.lastPathComponent, bundleId];
		report(BSL(@"Installing with installd…"));

		NSError *error = nil;
		BOOL ok = NO;
		@try {
			if ([workspace respondsToSelector:@selector(installApplication:withOptions:error:usingBlock:)]) {
				__block NSInteger lastPercent = -1;
				ok = [workspace installApplication:[NSURL fileURLWithPath:path] withOptions:options error:&error usingBlock:^(NSDictionary *progress) {
					NSInteger percent = [progress[@"PercentComplete"] integerValue];
					NSString *step = [progress[@"Status"] isKindOfClass:[NSString class]] ? progress[@"Status"] : nil;
					if (percent == lastPercent) return;
					lastPercent = percent;
					[BSiTunesVersions log:@"installd: %%%ld %@", (long)percent, step ?: @""];
					report(BSLF(@"Installing with installd… %ld%%", (long)percent));
				}];
			} else {
				ok = [workspace installApplication:[NSURL fileURLWithPath:path] withOptions:options error:&error];
			}
		} @catch (NSException *exception) {
			[BSiTunesVersions log:@"installd: istisna %@: %@", exception.name, exception.reason];
			finish(BSLF(@"installd couldn't be called (%@).", exception.name));
			return;
		}

		if (ok) {
			[BSiTunesVersions log:@"installd: kurulum tamam"];
			finish(nil);
			return;
		}
		[BSiTunesVersions log:@"installd: hata %@ %ld: %@ %@", error.domain, (long)error.code, error.localizedDescription, error.userInfo];
		// LaunchServices (lsd) isteği iletmediyse installd'ye doğrudan gidilir.
		[BSiTunesVersions log:@"installd: LaunchServices yolu olmadı, doğrudan installd deneniyor"];
		NSString *directProblem = [self installDirectlyAtPath:path options:options report:report];
		if (!directProblem) {
			[BSiTunesVersions log:@"installd (doğrudan): kurulum tamam"];
			finish(nil);
			return;
		}
		NSString *friendly = [self explain:error];
		NSString *detail = error.localizedDescription ?: BSL(@"Unknown error");
		// Eski doğrudan yol bu iOS'ta yoksa ikinci satır yanıltıcı olur ("installd kullanılamıyor"): eklenmez.
		BOOL directMissing = [directProblem isEqualToString:BSL(@"installd can't be used on this iOS version.")];
		NSString *main = BSLF(@"installd couldn't install the app: %@", detail);
		if (friendly) finish([NSString stringWithFormat:@"%@\n\n(%@)", friendly, detail]);
		else finish(directMissing ? main : [NSString stringWithFormat:@"%@\n\n%@", main, directProblem]);
	});
}

@end
