#import "BSAppManager.h"
#import "BSPrivate.h"
#import "BSLocalization.h"
#import "BSIPALibrary.h"
#import "BSiTunesVersions.h"

@implementation BSAppManager

+ (LSApplicationWorkspace *)workspace
{
	return [NSClassFromString(@"LSApplicationWorkspace") defaultWorkspace];
}

+ (BOOL)openBundleId:(NSString *)bundleId
{
	if (!bundleId.length) return NO;
	LSApplicationWorkspace *workspace = [self workspace];
	if (![workspace respondsToSelector:@selector(openApplicationWithBundleID:)]) return NO;
	return [workspace openApplicationWithBundleID:bundleId];
}

+ (void)clearDataForBundleId:(NSString *)bundleId completion:(void (^)(NSString *))completion
{
	void (^finish)(NSString *) = ^(NSString *e) { dispatch_async(dispatch_get_main_queue(), ^{ completion(e); }); };
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		Class proxyClass = NSClassFromString(@"LSApplicationProxy");
		LSApplicationProxy *proxy = [proxyClass respondsToSelector:@selector(applicationProxyForIdentifier:)] ? [proxyClass applicationProxyForIdentifier:bundleId] : nil;
		NSString *container = [proxy respondsToSelector:@selector(dataContainerURL)] ? proxy.dataContainerURL.path : nil;
		// Güvenlik: sadece uygulama veri kapsayıcısı silinir, başka bir klasör asla.
		if (container.length < 30 || ![container containsString:@"/Containers/Data/Application/"]) {
			finish(BSL(@"The app's data folder couldn't be found."));
			return;
		}
		NSFileManager *fm = [NSFileManager defaultManager];
		NSError *error = nil;
		NSUInteger failed = 0;
		for (NSString *item in [fm contentsOfDirectoryAtPath:container error:&error]) {
			// Kapsayıcının kimlik dosyası korunur; yoksa iOS kapsayıcıyı tanımaz.
			if ([item hasPrefix:@".com.apple.mobile_container_manager"]) continue;
			if (![fm removeItemAtPath:[container stringByAppendingPathComponent:item] error:nil]) failed++;
		}
		for (NSString *folder in @[@"Documents", @"Library", @"Library/Caches", @"Library/Preferences", @"tmp"])
			[fm createDirectoryAtPath:[container stringByAppendingPathComponent:folder] withIntermediateDirectories:YES attributes:nil error:nil];
		[BSiTunesVersions log:@"veri temizleme: %@ (%lu öğe silinemedi)", bundleId, (unsigned long)failed];
		finish(failed ? BSLF(@"%lu items couldn't be deleted.", (unsigned long)failed) : nil);
	});
}

+ (NSArray<BSIPAInfo *> *)cachedIPAsForBundleId:(NSString *)bundleId
{
	NSMutableArray *list = [NSMutableArray array];
	for (BSIPAInfo *info in [BSIPALibrary allIPAs]) if ([info.bundleId isEqualToString:bundleId]) [list addObject:info];
	return list;
}

+ (NSUInteger)cachedIPACountForBundleId:(NSString *)bundleId
{
	return bundleId.length ? [self cachedIPAsForBundleId:bundleId].count : 0;
}

+ (NSUInteger)deleteCachedIPAsForBundleId:(NSString *)bundleId
{
	NSUInteger deleted = 0;
	for (BSIPAInfo *info in [self cachedIPAsForBundleId:bundleId]) if ([BSIPALibrary deleteIPA:info error:nil]) deleted++;
	return deleted;
}

+ (void)uninstallBundleId:(NSString *)bundleId completion:(void (^)(NSString *))completion
{
	void (^finish)(NSString *) = ^(NSString *e) { dispatch_async(dispatch_get_main_queue(), ^{ completion(e); }); };
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		LSApplicationWorkspace *workspace = [self workspace];
		if (![workspace respondsToSelector:@selector(uninstallApplication:withOptions:)]) { finish(BSL(@"Apps can't be deleted on this iOS version.")); return; }
		BOOL ok = NO;
		@try { ok = [workspace uninstallApplication:bundleId withOptions:nil]; }
		@catch (NSException *e) { [BSiTunesVersions log:@"silme: istisna %@", e.reason]; }
		[BSiTunesVersions log:@"silme: %@ %@", bundleId, ok ? @"tamam" : @"başarısız"];
		finish(ok ? nil : BSL(@"The app couldn't be deleted."));
	});
}

@end
