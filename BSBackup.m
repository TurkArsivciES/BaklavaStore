#import "BSBackup.h"
#import "BSPrivate.h"
#import "BSZip.h"

static NSString *const kBSBackupsDir = @"/var/mobile/Documents/BaklavaStore/Backups";

// Yedeğe alınmayacak klasörler (önbellek ve geçici dosyalar, uygulama kendisi yeniden oluşturur)
static NSArray<NSString *> *BSSkippedPaths(void)
{
	return @[@"tmp", @"Library/Caches", @"Library/Saved Application State", @"SystemData",
	         @".com.apple.mobile_container_manager.metadata.plist"];
}

static void BSMain(void (^block)(void))
{
	if ([NSThread isMainThread]) block();
	else dispatch_async(dispatch_get_main_queue(), block);
}

@implementation BSBackupInfo
@end

@implementation BSBackup

#pragma mark - Yardımcılar

+ (NSString *)backupsDirectory
{
	return kBSBackupsDir;
}

+ (LSApplicationProxy *)proxyForBundleId:(NSString *)bundleId
{
	Class cls = NSClassFromString(@"LSApplicationProxy");
	if (![cls respondsToSelector:@selector(applicationProxyForIdentifier:)]) return nil;
	LSApplicationProxy *proxy = [cls applicationProxyForIdentifier:bundleId];
	if ([proxy respondsToSelector:@selector(isInstalled)] && !proxy.installed) return nil;
	return proxy;
}

+ (BOOL)isInstalled:(NSString *)bundleId
{
	return [self proxyForBundleId:bundleId] != nil;
}

+ (NSString *)installedVersionForBundleId:(NSString *)bundleId
{
	LSApplicationProxy *proxy = [self proxyForBundleId:bundleId];
	if (!proxy) return nil;
	NSString *v = [proxy respondsToSelector:@selector(shortVersionString)] ? proxy.shortVersionString : nil;
	return v.length ? v : nil;
}

+ (unsigned long long)sizeOfPath:(NSString *)path
{
	unsigned long long total = 0;
	NSDirectoryEnumerator *e = [[NSFileManager defaultManager] enumeratorAtPath:path];
	for (NSString *rel in e) {
		NSDictionary *attrs = e.fileAttributes;
		if ([attrs[NSFileType] isEqualToString:NSFileTypeRegular]) total += [attrs[NSFileSize] unsignedLongLongValue];
	}
	return total;
}

// src klasörünün içeriğini dst'ye kopyalar; skip listesindeki göreli yolları atlar
+ (BOOL)copyContentsOf:(NSString *)src to:(NSString *)dst skip:(NSArray<NSString *> *)skip error:(NSString **)errorMessage
{
	NSFileManager *fm = [NSFileManager defaultManager];
	NSError *err = nil;
	if (![fm createDirectoryAtPath:dst withIntermediateDirectories:YES attributes:nil error:&err]) {
		if (errorMessage) *errorMessage = err.localizedDescription;
		return NO;
	}
	NSArray *items = [fm contentsOfDirectoryAtPath:src error:&err];
	if (!items) {
		if (errorMessage) *errorMessage = [NSString stringWithFormat:@"Klasör okunamadı: %@", err.localizedDescription];
		return NO;
	}
	for (NSString *name in items) {
		if ([skip containsObject:name]) continue;
		NSString *from = [src stringByAppendingPathComponent:name];
		NSString *to = [dst stringByAppendingPathComponent:name];

		// Alt klasörde atlanacak bir yol varsa (örn. Library/Caches) içine girip tek tek kopyala
		NSMutableArray *childSkip = [NSMutableArray array];
		NSString *prefix = [name stringByAppendingString:@"/"];
		for (NSString *s in skip) if ([s hasPrefix:prefix]) [childSkip addObject:[s substringFromIndex:prefix.length]];

		BOOL isDir = NO;
		[fm fileExistsAtPath:from isDirectory:&isDir];
		if (isDir && childSkip.count) {
			if (![self copyContentsOf:from to:to skip:childSkip error:errorMessage]) return NO;
		} else {
			[fm removeItemAtPath:to error:nil];
			if (![fm copyItemAtPath:from toPath:to error:&err]) {
				if (errorMessage) *errorMessage = [NSString stringWithFormat:@"%@ kopyalanamadı: %@", name, err.localizedDescription];
				return NO;
			}
		}
	}
	return YES;
}

+ (NSString *)safeFileName:(NSString *)s
{
	NSCharacterSet *bad = [[NSCharacterSet characterSetWithCharactersInString:@"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-"] invertedSet];
	return [[s componentsSeparatedByCharactersInSet:bad] componentsJoinedByString:@"_"];
}

#pragma mark - Liste

+ (NSArray<BSBackupInfo *> *)allBackups
{
	NSFileManager *fm = [NSFileManager defaultManager];
	NSMutableArray *list = [NSMutableArray array];
	for (NSString *dir in [fm contentsOfDirectoryAtPath:kBSBackupsDir error:nil]) {
		NSString *path = [kBSBackupsDir stringByAppendingPathComponent:dir];
		NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[path stringByAppendingPathComponent:@"Info.plist"]];
		if (![info isKindOfClass:[NSDictionary class]] || ![info[@"bundleId"] isKindOfClass:[NSString class]]) continue;
		BSBackupInfo *b = [BSBackupInfo new];
		b.path = path;
		b.bundleId = info[@"bundleId"];
		b.name = [info[@"name"] isKindOfClass:[NSString class]] ? info[@"name"] : b.bundleId;
		b.version = [info[@"version"] isKindOfClass:[NSString class]] ? info[@"version"] : nil;
		b.build = [info[@"build"] isKindOfClass:[NSString class]] ? info[@"build"] : nil;
		b.date = [info[@"date"] isKindOfClass:[NSDate class]] ? info[@"date"] : nil;
		b.size = [info[@"size"] respondsToSelector:@selector(unsignedLongLongValue)] ? [info[@"size"] unsignedLongLongValue] : 0;
		[list addObject:b];
	}
	[list sortUsingComparator:^NSComparisonResult(BSBackupInfo *a, BSBackupInfo *b) {
		return [(b.date ?: [NSDate distantPast]) compare:(a.date ?: [NSDate distantPast])];
	}];
	return list;
}

#pragma mark - Yedekle

+ (void)backupBundleId:(NSString *)bundleId completion:(void (^)(BSBackupInfo *, NSString *))completion
{
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		LSApplicationProxy *proxy = [self proxyForBundleId:bundleId];
		NSString *container = [proxy respondsToSelector:@selector(dataContainerURL)] ? proxy.dataContainerURL.path : nil;
		if (!proxy || container.length == 0) {
			BSMain(^{ completion(nil, @"Uygulama bulunamadı ya da veri klasörü yok."); });
			return;
		}

		NSDate *now = [NSDate date];
		NSDateFormatter *df = [NSDateFormatter new];
		df.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
		df.dateFormat = @"yyyy-MM-dd_HH-mm-ss";
		NSString *folder = [NSString stringWithFormat:@"%@_%@", [self safeFileName:bundleId], [df stringFromDate:now]];
		NSString *path = [kBSBackupsDir stringByAppendingPathComponent:folder];
		NSString *dataPath = [path stringByAppendingPathComponent:@"Data"];

		NSString *error = nil;
		if (![self copyContentsOf:container to:dataPath skip:BSSkippedPaths() error:&error]) {
			[[NSFileManager defaultManager] removeItemAtPath:path error:nil];
			BSMain(^{ completion(nil, [NSString stringWithFormat:@"Yedek alınamadı: %@", error]); });
			return;
		}

		BSBackupInfo *b = [BSBackupInfo new];
		b.path = path;
		b.bundleId = bundleId;
		b.name = proxy.localizedName ?: bundleId;
		b.version = [proxy respondsToSelector:@selector(shortVersionString)] ? proxy.shortVersionString : nil;
		b.build = [proxy respondsToSelector:@selector(bundleVersion)] ? proxy.bundleVersion : nil;
		b.date = now;
		b.size = [self sizeOfPath:dataPath];

		NSMutableDictionary *info = [NSMutableDictionary dictionary];
		info[@"bundleId"] = b.bundleId;
		info[@"name"] = b.name;
		if (b.version) info[@"version"] = b.version;
		if (b.build) info[@"build"] = b.build;
		info[@"date"] = b.date;
		info[@"size"] = @(b.size);
		info[@"createdBy"] = @"BaklavaStore";
		[info writeToFile:[path stringByAppendingPathComponent:@"Info.plist"] atomically:YES];

		BSMain(^{ completion(b, nil); });
	});
}

#pragma mark - Geri yükle

+ (void)restoreBackup:(BSBackupInfo *)backup completion:(void (^)(NSString *))completion
{
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		LSApplicationProxy *proxy = [self proxyForBundleId:backup.bundleId];
		NSString *container = [proxy respondsToSelector:@selector(dataContainerURL)] ? proxy.dataContainerURL.path : nil;
		if (!proxy || container.length == 0) {
			BSMain(^{ completion(@"Uygulama kurulu değil. Önce uygulamayı kur, sonra yedeği geri yükle."); });
			return;
		}
		NSString *dataPath = [backup.path stringByAppendingPathComponent:@"Data"];
		NSFileManager *fm = [NSFileManager defaultManager];
		if (![fm fileExistsAtPath:dataPath]) {
			BSMain(^{ completion(@"Yedeğin veri klasörü bulunamadı."); });
			return;
		}

		// Mevcut verileri sil (atlanan klasörler hariç: önbellek vs. olduğu gibi kalır, sonra temizlenir)
		for (NSString *name in [fm contentsOfDirectoryAtPath:container error:nil]) {
			if ([name isEqualToString:@"SystemData"] || [name isEqualToString:@".com.apple.mobile_container_manager.metadata.plist"]) continue;
			NSString *p = [container stringByAppendingPathComponent:name];
			if ([name isEqualToString:@"Library"]) {
				// Library'nin içini temizle, klasörün kendisi kalsın
				for (NSString *sub in [fm contentsOfDirectoryAtPath:p error:nil]) {
					[fm removeItemAtPath:[p stringByAppendingPathComponent:sub] error:nil];
				}
			} else {
				[fm removeItemAtPath:p error:nil];
			}
		}

		NSString *error = nil;
		if (![self copyContentsOf:dataPath to:container skip:@[@".com.apple.mobile_container_manager.metadata.plist", @"SystemData"] error:&error]) {
			BSMain(^{ completion([NSString stringWithFormat:@"Geri yükleme yarıda kaldı: %@", error]); });
			return;
		}
		// Uygulamanın yazabilmesi için izinleri düzelt
		NSDirectoryEnumerator *e = [fm enumeratorAtPath:container];
		for (NSString *rel in e) {
			NSString *p = [container stringByAppendingPathComponent:rel];
			BOOL dir = [e.fileAttributes[NSFileType] isEqualToString:NSFileTypeDirectory];
			[fm setAttributes:@{NSFilePosixPermissions: dir ? @0755 : @0644} ofItemAtPath:p error:nil];
		}
		BSMain(^{ completion(nil); });
	});
}

#pragma mark - Sil / Paylaş

+ (BOOL)deleteBackup:(BSBackupInfo *)backup error:(NSString **)errorMessage
{
	if (![backup.path hasPrefix:kBSBackupsDir]) {
		if (errorMessage) *errorMessage = @"Geçersiz yedek yolu.";
		return NO;
	}
	NSError *err = nil;
	if (![[NSFileManager defaultManager] removeItemAtPath:backup.path error:&err]) {
		if (errorMessage) *errorMessage = err.localizedDescription;
		return NO;
	}
	return YES;
}

+ (void)zipBackup:(BSBackupInfo *)backup completion:(void (^)(NSURL *, NSString *))completion
{
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		NSString *root = backup.path.lastPathComponent;
		NSString *zipPath = [NSTemporaryDirectory() stringByAppendingPathComponent:[root stringByAppendingString:@".zip"]];
		NSString *error = nil;
		BOOL ok = [BSZip zipDirectory:backup.path toFile:zipPath rootName:root error:&error];
		BSMain(^{ completion(ok ? [NSURL fileURLWithPath:zipPath] : nil, ok ? nil : (error ?: @"Bilinmeyen hata")); });
	});
}

@end
