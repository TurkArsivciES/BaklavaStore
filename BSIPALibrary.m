#import "BSIPALibrary.h"
#import "BSZipReader.h"
#import "BSMachO.h"
#import "BSLocalization.h"

static const NSInteger kBSCacheFormat = 3;   // 2: versionIds, 3: binaryMinimumOS

#pragma mark - Okuma yardımcıları (IPA içi)

typedef struct { const uint8_t *bytes; size_t length; } BSBuffer;

static size_t BSBufferRead(void *ctx, uint64_t offset, void *dst, size_t len)
{
	BSBuffer *b = ctx;
	if (offset >= b->length) return 0;
	if (offset + len > b->length) len = (size_t)(b->length - offset);
	memcpy(dst, b->bytes + offset, len);
	return len;
}

typedef struct { BSZipArchive *zip; uint64_t base; uint64_t length; } BSStoredEntry;

static size_t BSStoredRead(void *ctx, uint64_t offset, void *dst, size_t len)
{
	BSStoredEntry *s = ctx;
	if (offset >= s->length) return 0;
	if (offset + len > s->length) len = (size_t)(s->length - offset);
	return BSZipReadRaw(s->zip, s->base + offset, dst, len);
}

static NSData *BSZipData(BSZipArchive *zip, const BSZipEntry *entry, uint64_t maxBytes)
{
	if (!entry) return nil;
	uint8_t *buf = NULL;
	int64_t n = BSZipRead(zip, entry, maxBytes, &buf);
	if (n < 0) return nil;
	return [NSData dataWithBytesNoCopy:buf length:(NSUInteger)n freeWhenDone:YES];
}

static id BSPlist(NSData *data)
{
	if (!data) return nil;
	id plist = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil];
	return [plist isKindOfClass:[NSDictionary class]] ? plist : nil;
}

static NSString *BSString(id v)
{
	if ([v isKindOfClass:[NSString class]]) return [(NSString *)v length] ? v : nil;
	if ([v isKindOfClass:[NSNumber class]]) return [v stringValue];
	return nil;
}

// Sayı listesine çevirir (plist'te sayı ya da metin olabilir)
NSArray<NSNumber *> *BSVersionIdList(id value)
{
	if (![value isKindOfClass:[NSArray class]]) return nil;
	NSMutableArray *ids = [NSMutableArray array];
	for (id item in value) {
		long long n = [item respondsToSelector:@selector(longLongValue)] ? [item longLongValue] : 0;
		if (n > 0) [ids addObject:@(n)];
	}
	return ids.count ? ids : nil;
}

static NSString *BSDateString(id v)
{
	static NSDateFormatter *out;
	static NSISO8601DateFormatter *iso;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		out = [NSDateFormatter new];
		out.dateStyle = NSDateFormatterMediumStyle;
		out.timeStyle = NSDateFormatterNoStyle;
		iso = [NSISO8601DateFormatter new];
	});
	NSDate *date = nil;
	if ([v isKindOfClass:[NSDate class]]) date = v;
	else if ([v isKindOfClass:[NSString class]]) date = [iso dateFromString:v];
	if (date) {
		return BSDateText(date);
	}
	return BSString(v);
}

#pragma mark - BSIPAInfo

@implementation BSIPAInfo

- (NSString *)architectureDescription
{
	NSMutableArray *list = [NSMutableArray array];
	if (self.architectures & BSArchARMv6) [list addObject:@"armv6"];
	if (self.architectures & BSArchARMv7) [list addObject:@"armv7"];
	if (self.architectures & BSArchARMv7s) [list addObject:@"armv7s"];
	if (self.architectures & BSArchARM64) [list addObject:@"arm64"];
	if (self.architectures & BSArchARM64e) [list addObject:@"arm64e"];
	if (self.architectures & BSArchOther) [list addObject:@"?"];
	return list.count ? [list componentsJoinedByString:@" + "] : nil;
}

- (BOOL)contains32Bit
{
	return (self.architectures & BSArch32BitMask) != 0;
}

// Önbellek için sözlüğe çevirme
- (NSDictionary *)cacheDictionary
{
	NSMutableDictionary *d = [NSMutableDictionary dictionary];
	d[@"format"] = @(kBSCacheFormat);
	d[@"fileSize"] = @(self.fileSize);
	if (self.fileDate) d[@"fileDate"] = self.fileDate;
	d[@"readable"] = @(self.readable);
	if (self.name) d[@"name"] = self.name;
	if (self.bundleId) d[@"bundleId"] = self.bundleId;
	if (self.version) d[@"version"] = self.version;
	if (self.build) d[@"build"] = self.build;
	if (self.minimumOS) d[@"minimumOS"] = self.minimumOS;
	if (self.binaryMinimumOS) d[@"binaryMinimumOS"] = self.binaryMinimumOS;
	d[@"architectures"] = @(self.architectures);
	d[@"encryption"] = @(self.encryption);
	d[@"hasStoreMetadata"] = @(self.hasStoreMetadata);
	if (self.artistName) d[@"artistName"] = self.artistName;
	if (self.genre) d[@"genre"] = self.genre;
	if (self.releaseDate) d[@"releaseDate"] = self.releaseDate;
	if (self.purchaseDate) d[@"purchaseDate"] = self.purchaseDate;
	d[@"itemId"] = @(self.itemId);
	d[@"versionId"] = @(self.versionId);
	if (self.versionIds.count) d[@"versionIds"] = self.versionIds;
	if (self.appleId) d[@"appleId"] = self.appleId;
	d[@"hasPersonalInfo"] = @(self.hasPersonalInfo);
	if (self.iconPath) d[@"iconFile"] = self.iconPath.lastPathComponent;
	return d;
}

- (void)applyCacheDictionary:(NSDictionary *)d iconDirectory:(NSString *)iconDir
{
	self.readable = [d[@"readable"] boolValue];
	self.name = BSString(d[@"name"]);
	self.bundleId = BSString(d[@"bundleId"]);
	self.version = BSString(d[@"version"]);
	self.build = BSString(d[@"build"]);
	self.minimumOS = BSString(d[@"minimumOS"]);
	self.binaryMinimumOS = BSString(d[@"binaryMinimumOS"]);
	self.architectures = (uint32_t)[d[@"architectures"] unsignedIntValue];
	self.encryption = (BSEncryptionState)[d[@"encryption"] integerValue];
	self.hasStoreMetadata = [d[@"hasStoreMetadata"] boolValue];
	self.artistName = BSString(d[@"artistName"]);
	self.genre = BSString(d[@"genre"]);
	self.releaseDate = BSString(d[@"releaseDate"]);
	self.purchaseDate = BSString(d[@"purchaseDate"]);
	self.itemId = [d[@"itemId"] longLongValue];
	self.versionId = [d[@"versionId"] longLongValue];
	self.versionIds = BSVersionIdList(d[@"versionIds"]);
	self.appleId = BSString(d[@"appleId"]);
	self.hasPersonalInfo = [d[@"hasPersonalInfo"] boolValue];
	NSString *iconFile = BSString(d[@"iconFile"]);
	if (iconFile) {
		NSString *p = [iconDir stringByAppendingPathComponent:iconFile];
		if ([[NSFileManager defaultManager] fileExistsAtPath:p]) self.iconPath = p;
	}
}

@end

#pragma mark - BSIPALibrary

@implementation BSIPALibrary

+ (NSString *)directory
{
	return [BSIPAExport exportsDirectory];
}

+ (NSString *)cacheDirectory
{
	return [[self directory] stringByAppendingPathComponent:@".cache"];
}

+ (NSString *)cachePathForFile:(NSString *)fileName
{
	return [[self cacheDirectory] stringByAppendingPathComponent:[fileName stringByAppendingString:@".plist"]];
}

+ (NSString *)iconPathForFile:(NSString *)fileName
{
	return [[self cacheDirectory] stringByAppendingPathComponent:[fileName stringByAppendingString:@".png"]];
}

+ (NSArray<BSIPAInfo *> *)allIPAs
{
	NSFileManager *fm = [NSFileManager defaultManager];
	NSMutableArray *list = [NSMutableArray array];
	for (NSString *name in [fm contentsOfDirectoryAtPath:[self directory] error:nil]) {
		if ([name hasPrefix:@"."] || ![name.pathExtension.lowercaseString isEqualToString:@"ipa"]) continue;
		@autoreleasepool {
			BSIPAInfo *info = [self infoForPath:[[self directory] stringByAppendingPathComponent:name]];
			if (info) [list addObject:info];
		}
	}
	return list;
}

+ (BSIPAInfo *)infoForPath:(NSString *)path
{
	NSFileManager *fm = [NSFileManager defaultManager];
	NSDictionary *attrs = [fm attributesOfItemAtPath:path error:nil];
	if (![attrs[NSFileType] isEqualToString:NSFileTypeRegular]) return nil;

	BSIPAInfo *info = [BSIPAInfo new];
	info.path = path;
	info.fileName = path.lastPathComponent;
	info.fileSize = [attrs[NSFileSize] unsignedLongLongValue];
	info.fileDate = attrs[NSFileModificationDate];
	info.encryption = BSEncryptionUnknown;

	// Önbellek: dosya boyutu ve tarihi aynıysa tekrar okumaya gerek yok
	NSString *cachePath = [self cachePathForFile:info.fileName];
	NSDictionary *cached = [NSDictionary dictionaryWithContentsOfFile:cachePath];
	if ([cached[@"format"] integerValue] == kBSCacheFormat &&
	    [cached[@"fileSize"] unsignedLongLongValue] == info.fileSize &&
	    [cached[@"fileDate"] isKindOfClass:[NSDate class]] && info.fileDate &&
	    fabs([cached[@"fileDate"] timeIntervalSinceDate:info.fileDate]) < 1) {
		[info applyCacheDictionary:cached iconDirectory:[self cacheDirectory]];
		return info;
	}

	[self readIPA:info];
	[fm createDirectoryAtPath:[self cacheDirectory] withIntermediateDirectories:YES attributes:nil error:nil];
	[[info cacheDictionary] writeToFile:cachePath atomically:YES];
	return info;
}

// IPA'nın içine bakıp bilgileri doldurur
+ (void)readIPA:(BSIPAInfo *)info
{
	BSZipArchive *zip = BSZipOpen(info.path.fileSystemRepresentation);
	if (!zip) return;

	// Payload/<Ad>.app/Info.plist
	NSString *appDir = nil;
	for (size_t i = 0; i < BSZipCount(zip); i++) {
		NSString *n = [NSString stringWithUTF8String:BSZipEntryAt(zip, i)->name];
		NSArray *parts = [n componentsSeparatedByString:@"/"];
		if (parts.count == 3 && [parts[0] isEqualToString:@"Payload"] && [parts[1] hasSuffix:@".app"] && [parts[2] isEqualToString:@"Info.plist"]) {
			appDir = [NSString stringWithFormat:@"Payload/%@/", parts[1]];
			break;
		}
	}
	NSDictionary *plist = appDir ? BSPlist(BSZipData(zip, BSZipFind(zip, [appDir stringByAppendingString:@"Info.plist"].UTF8String), 8 << 20)) : nil;
	if (!plist) { BSZipClose(zip); return; }
	info.readable = YES;

	info.bundleId = BSString(plist[@"CFBundleIdentifier"]);
	info.name = BSString(plist[@"CFBundleDisplayName"]) ?: BSString(plist[@"CFBundleName"]) ?: info.fileName.stringByDeletingPathExtension;
	info.version = BSString(plist[@"CFBundleShortVersionString"]);
	info.build = BSString(plist[@"CFBundleVersion"]);
	info.minimumOS = BSString(plist[@"MinimumOSVersion"]);

	// Ana dosya: mimariler ve şifreleme
	NSString *executable = BSString(plist[@"CFBundleExecutable"]);
	const BSZipEntry *exe = executable ? BSZipFind(zip, [appDir stringByAppendingString:executable].UTF8String) : NULL;
	if (exe) {
		BSMachOInfo m = { 0, -1, 0 };
		int64_t stored = BSZipStoredDataOffset(zip, exe);
		if (stored >= 0) {
			BSStoredEntry s = { zip, (uint64_t)stored, exe->size };
			m = BSMachOInspect(BSStoredRead, &s);
		} else {
			// Sıkıştırılmışsa başını açmak yeterli (başlıklar baştadır)
			NSData *head = BSZipData(zip, exe, 8 << 20);
			if (head) {
				BSBuffer b = { head.bytes, head.length };
				m = BSMachOInspect(BSBufferRead, &b);
			}
		}
		if (m.valid) {
			info.architectures = m.archs;
			info.encryption = m.encrypted < 0 ? BSEncryptionUnknown : (m.encrypted ? BSEncryptionFairPlay : BSEncryptionNone);
			if (m.minOS) { char v[16]; BSMachOVersionString(m.minOS, v, sizeof(v)); info.binaryMinimumOS = @(v); }
		}
	}

	// iTunesMetadata.plist
	NSDictionary *meta = BSPlist(BSZipData(zip, BSZipFind(zip, "iTunesMetadata.plist"), 4 << 20));
	if (meta) {
		info.hasStoreMetadata = YES;
		NSDictionary *download = [meta[@"com.apple.iTunesStore.downloadInfo"] isKindOfClass:[NSDictionary class]] ? meta[@"com.apple.iTunesStore.downloadInfo"] : nil;
		NSDictionary *account = [download[@"accountInfo"] isKindOfClass:[NSDictionary class]] ? download[@"accountInfo"] : nil;
		info.artistName = BSString(meta[@"artistName"]) ?: BSString(meta[@"playlistArtistName"]);
		info.genre = BSString(meta[@"genre"]);
		info.releaseDate = BSDateString(meta[@"releaseDate"]);
		info.purchaseDate = BSDateString(meta[@"purchaseDate"]) ?: BSDateString(download[@"purchaseDate"]);
		info.itemId = [BSString(meta[@"itemId"]) longLongValue];
		info.versionId = [BSString(meta[@"softwareVersionExternalIdentifier"]) longLongValue];
		info.versionIds = BSVersionIdList(meta[@"softwareVersionExternalIdentifiers"]);
		info.appleId = BSString(meta[@"apple-id"]) ?: BSString(meta[@"appleId"]) ?: BSString(account[@"AppleID"]);
		info.hasPersonalInfo = info.appleId != nil || account != nil || BSString(meta[@"userName"]) != nil;
		if (!info.name) info.name = BSString(meta[@"itemName"]);
	}

	// İkon: Info.plist'teki ikon adlarıyla başlayan en büyük PNG
	NSMutableArray<NSString *> *bases = [NSMutableArray array];
	for (NSString *key in @[@"CFBundleIcons", @"CFBundleIcons~ipad"]) {
		NSDictionary *icons = [plist[key] isKindOfClass:[NSDictionary class]] ? plist[key] : nil;
		NSDictionary *primary = [icons[@"CFBundlePrimaryIcon"] isKindOfClass:[NSDictionary class]] ? icons[@"CFBundlePrimaryIcon"] : nil;
		NSArray *files = [primary[@"CFBundleIconFiles"] isKindOfClass:[NSArray class]] ? primary[@"CFBundleIconFiles"] : nil;
		for (id f in files) if (BSString(f)) [bases addObject:[BSString(f) stringByDeletingPathExtension]];
	}
	NSArray *legacy = [plist[@"CFBundleIconFiles"] isKindOfClass:[NSArray class]] ? plist[@"CFBundleIconFiles"] : nil;
	for (id f in legacy) if (BSString(f)) [bases addObject:[BSString(f) stringByDeletingPathExtension]];
	if (BSString(plist[@"CFBundleIconFile"])) [bases addObject:[BSString(plist[@"CFBundleIconFile"]) stringByDeletingPathExtension]];
	if (bases.count == 0) [bases addObjectsFromArray:@[@"AppIcon", @"Icon"]];

	const BSZipEntry *best = NULL;
	for (size_t i = 0; i < BSZipCount(zip); i++) {
		const BSZipEntry *e = BSZipEntryAt(zip, i);
		NSString *n = [NSString stringWithUTF8String:e->name];
		if (![n hasPrefix:appDir] || ![n.lowercaseString hasSuffix:@".png"]) continue;
		NSString *file = [n substringFromIndex:appDir.length];
		if ([file containsString:@"/"] || e->size > (4 << 20)) continue;
		for (NSString *base in bases) {
			if (base.length && [file hasPrefix:base]) {
				if (!best || e->size > best->size) best = e;
				break;
			}
		}
	}
	if (best) {
		NSData *png = BSZipData(zip, best, 0);
		if (png.length) {
			NSString *iconPath = [self iconPathForFile:info.fileName];
			[[NSFileManager defaultManager] createDirectoryAtPath:[self cacheDirectory] withIntermediateDirectories:YES attributes:nil error:nil];
			if ([png writeToFile:iconPath atomically:YES]) info.iconPath = iconPath;
		}
	}
	BSZipClose(zip);
}

+ (BOOL)deleteIPA:(BSIPAInfo *)info error:(NSString **)errorMessage
{
	if (![info.path.stringByDeletingLastPathComponent isEqualToString:[self directory]]) {
		if (errorMessage) *errorMessage = BSL(@"Invalid file path.");
		return NO;
	}
	NSFileManager *fm = [NSFileManager defaultManager];
	NSError *err = nil;
	if (![fm removeItemAtPath:info.path error:&err]) {
		if (errorMessage) *errorMessage = err.localizedDescription;
		return NO;
	}
	[fm removeItemAtPath:[self cachePathForFile:info.fileName] error:nil];
	[fm removeItemAtPath:[self iconPathForFile:info.fileName] error:nil];
	return YES;
}

@end
