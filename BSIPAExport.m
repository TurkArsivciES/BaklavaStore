#import "BSIPAExport.h"
#import "BSPrivate.h"
#import "BSZip.h"
#include <stdio.h>

static NSString *const kBSExportsDir = @"/var/mobile/Documents/BaklavaStore/IPAs";

static void BSMain(void (^block)(void))
{
	if ([NSThread isMainThread]) block();
	else dispatch_async(dispatch_get_main_queue(), block);
}

#pragma mark - Mach-O okuma

static uint32_t BSRead32LE(const uint8_t *p) { return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24); }
static uint32_t BSRead32BE(const uint8_t *p) { return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | (uint32_t)p[3]; }
static uint64_t BSRead64BE(const uint8_t *p) { return ((uint64_t)BSRead32BE(p) << 32) | BSRead32BE(p + 4); }

// offset'teki tek mimarili Mach-O'yu inceler: 1 = şifreli, 0 = şifresiz, -1 = okunamadı
static int BSSliceEncryption(FILE *f, uint64_t offset)
{
	uint8_t header[32];
	if (fseeko(f, (off_t)offset, SEEK_SET) != 0 || fread(header, 1, sizeof(header), f) != sizeof(header)) return -1;
	uint32_t magic = BSRead32LE(header);
	size_t headerSize;
	if (magic == 0xFEEDFACFu) headerSize = 32;        // 64 bit
	else if (magic == 0xFEEDFACEu) headerSize = 28;   // 32 bit
	else return -1;
	uint32_t ncmds = BSRead32LE(header + 16);
	uint32_t sizeofcmds = BSRead32LE(header + 20);
	if (sizeofcmds == 0 || sizeofcmds > 16 * 1024 * 1024) return -1;

	NSMutableData *cmds = [NSMutableData dataWithLength:sizeofcmds];
	if (fseeko(f, (off_t)(offset + headerSize), SEEK_SET) != 0 || fread(cmds.mutableBytes, 1, sizeofcmds, f) != sizeofcmds) return -1;
	const uint8_t *p = cmds.bytes;
	uint32_t pos = 0;
	int result = 0;
	for (uint32_t i = 0; i < ncmds && pos + 8 <= sizeofcmds; i++) {
		uint32_t cmd = BSRead32LE(p + pos);
		uint32_t cmdsize = BSRead32LE(p + pos + 4);
		if (cmdsize < 8 || pos + cmdsize > sizeofcmds) break;
		// LC_ENCRYPTION_INFO (0x21) / LC_ENCRYPTION_INFO_64 (0x2C): cryptid 16. baytta
		if ((cmd == 0x21 || cmd == 0x2C) && cmdsize >= 20) {
			if (BSRead32LE(p + pos + 16) != 0) result = 1;
		}
		pos += cmdsize;
	}
	return result;
}

#pragma mark -

@implementation BSIPAExport

+ (NSString *)exportsDirectory
{
	return kBSExportsDir;
}

+ (BSEncryptionState)encryptionStateOfExecutable:(NSString *)path
{
	FILE *f = fopen(path.fileSystemRepresentation, "rb");
	if (!f) return BSEncryptionUnknown;
	uint8_t head[8];
	int result = -1;
	if (fread(head, 1, sizeof(head), f) == sizeof(head)) {
		uint32_t beMagic = BSRead32BE(head);
		if (beMagic == 0xCAFEBABEu || beMagic == 0xCAFEBABFu) {
			// Çok mimarili (fat) dosya: her parçaya bak, biri şifreliyse şifreli say
			BOOL is64 = beMagic == 0xCAFEBABFu;
			uint32_t nfat = BSRead32BE(head + 4);
			size_t archSize = is64 ? 32 : 20;
			if (nfat > 0 && nfat < 32) {
				for (uint32_t i = 0; i < nfat; i++) {
					uint8_t arch[32];
					if (fseeko(f, (off_t)(8 + i * archSize), SEEK_SET) != 0 || fread(arch, 1, archSize, f) != archSize) break;
					uint64_t off = is64 ? BSRead64BE(arch + 8) : BSRead32BE(arch + 8);
					int r = BSSliceEncryption(f, off);
					if (r == 1) { result = 1; break; }
					if (r == 0) result = 0;
				}
			}
		} else {
			result = BSSliceEncryption(f, 0);
		}
	}
	fclose(f);
	return (BSEncryptionState)result;
}

+ (unsigned long long)sizeOfPath:(NSString *)path
{
	unsigned long long total = 0;
	NSDirectoryEnumerator *e = [[NSFileManager defaultManager] enumeratorAtPath:path];
	for (NSString *rel in e) {
		(void)rel;
		NSDictionary *attrs = e.fileAttributes;
		if ([attrs[NSFileType] isEqualToString:NSFileTypeRegular]) total += [attrs[NSFileSize] unsignedLongLongValue];
	}
	return total;
}

+ (NSString *)safeFileName:(NSString *)s
{
	// Harf (her dilden), rakam, boşluk ve . _ - dışındaki karakterleri at
	NSMutableCharacterSet *ok = [NSMutableCharacterSet alphanumericCharacterSet];
	[ok addCharactersInString:@" ._-"];
	NSString *clean = [[s componentsSeparatedByCharactersInSet:ok.invertedSet] componentsJoinedByString:@""];
	clean = [clean stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
	return clean.length ? clean : @"App";
}

// iTunesMetadata.plist içinden kişisel bilgileri siler
+ (NSData *)strippedMetadata:(NSData *)data
{
	NSPropertyListFormat format = NSPropertyListXMLFormat_v1_0;
	id plist = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListMutableContainersAndLeaves format:&format error:nil];
	if (![plist isKindOfClass:[NSMutableDictionary class]]) return nil;
	NSMutableDictionary *dict = plist;
	for (NSString *key in @[@"apple-id", @"appleId", @"AppleID", @"userName", @"UserName", @"purchaserID",
	                        @"downloaderID", @"DSPersonID", @"altDSID", @"AltDSID", @"FirstName", @"LastName"]) {
		[dict removeObjectForKey:key];
	}
	id downloadInfo = dict[@"com.apple.iTunesStore.downloadInfo"];
	if ([downloadInfo isKindOfClass:[NSMutableDictionary class]]) {
		[(NSMutableDictionary *)downloadInfo removeObjectForKey:@"accountInfo"];
	}
	return [NSPropertyListSerialization dataWithPropertyList:dict format:format options:0 error:nil];
}

+ (void)exportBundleId:(NSString *)bundleId
     stripPersonalInfo:(BOOL)stripPersonalInfo
              progress:(void (^)(double))progress
            completion:(void (^)(NSURL *, unsigned long long, BSEncryptionState, NSString *))completion
{
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		void (^fail)(NSString *) = ^(NSString *msg) {
			BSMain(^{ completion(nil, 0, BSEncryptionUnknown, msg); });
		};

		Class cls = NSClassFromString(@"LSApplicationProxy");
		LSApplicationProxy *proxy = [cls respondsToSelector:@selector(applicationProxyForIdentifier:)] ? [cls applicationProxyForIdentifier:bundleId] : nil;
		NSString *appPath = [proxy respondsToSelector:@selector(bundleURL)] ? proxy.bundleURL.path : nil;
		NSFileManager *fm = [NSFileManager defaultManager];
		BOOL isDir = NO;
		if (appPath.length == 0 || ![fm fileExistsAtPath:appPath isDirectory:&isDir] || !isDir) {
			fail(@"Uygulamanın paketi bulunamadı.");
			return;
		}

		NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[appPath stringByAppendingPathComponent:@"Info.plist"]];
		NSString *executable = [info[@"CFBundleExecutable"] isKindOfClass:[NSString class]] ? info[@"CFBundleExecutable"] : nil;
		if (!info || executable.length == 0) {
			fail(@"Uygulamanın paketi okunamadı. BaklavaStore'un gerekli izinleri olmayabilir.");
			return;
		}
		BSEncryptionState encryption = [self encryptionStateOfExecutable:[appPath stringByAppendingPathComponent:executable]];

		// Yer kontrolü (IPA sıkıştırmasız olduğu için uygulama boyutu kadar yer gerekir)
		unsigned long long total = [self sizeOfPath:appPath];
		[fm createDirectoryAtPath:kBSExportsDir withIntermediateDirectories:YES attributes:nil error:nil];
		NSDictionary *fsAttrs = [fm attributesOfFileSystemForPath:kBSExportsDir error:nil];
		unsigned long long freeSpace = [fsAttrs[NSFileSystemFreeSize] unsignedLongLongValue];
		if (fsAttrs && freeSpace < total + 100ull * 1024 * 1024) {
			NSString *need = [NSByteCountFormatter stringFromByteCount:(long long)total countStyle:NSByteCountFormatterCountStyleFile];
			NSString *have = [NSByteCountFormatter stringFromByteCount:(long long)freeSpace countStyle:NSByteCountFormatterCountStyleFile];
			fail([NSString stringWithFormat:@"Yeterli boş alan yok. Gereken: yaklaşık %@, boş: %@.", need, have]);
			return;
		}

		// Dosya adı: Ad_sürüm.ipa
		NSString *name = proxy.localizedName ?: bundleId;
		NSString *version = [proxy respondsToSelector:@selector(shortVersionString)] ? proxy.shortVersionString : nil;
		NSString *base = [self safeFileName:name];
		if (version.length) base = [base stringByAppendingFormat:@"_%@", [self safeFileName:version]];
		NSString *ipaPath = [kBSExportsDir stringByAppendingPathComponent:[base stringByAppendingString:@".ipa"]];
		NSString *partPath = [ipaPath stringByAppendingString:@".part"];

		NSString *error = nil;
		BSZipWriter *w = [[BSZipWriter alloc] initWithPath:partPath error:&error];
		if (!w) { fail(error); return; }
		w.totalBytes = total;
		if (progress) {
			w.progressHandler = ^(unsigned long long done, unsigned long long all) {
				double fraction = all ? (double)done / (double)all : 0;
				BSMain(^{ progress(MIN(1.0, fraction)); });
			};
		}

		// Payload/<Uygulama>.app
		NSString *zipAppName = [@"Payload" stringByAppendingPathComponent:appPath.lastPathComponent];
		if (![w addDirectory:appPath as:zipAppName error:&error]) {
			[w cancel];
			fail([NSString stringWithFormat:@"IPA oluşturulamadı: %@", error]);
			return;
		}

		// iTunesMetadata.plist (App Store uygulamalarında .app'in bir üst klasöründe durur)
		NSString *metaPath = [appPath.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"iTunesMetadata.plist"];
		NSData *meta = [NSData dataWithContentsOfFile:metaPath];
		if (meta) {
			NSData *toWrite = stripPersonalInfo ? [self strippedMetadata:meta] : meta;
			// Temizlenemezse kişisel bilgi sızmasın diye hiç eklenmez
			if (toWrite && ![w addData:toWrite as:@"iTunesMetadata.plist" error:&error]) {
				[w cancel];
				fail([NSString stringWithFormat:@"IPA oluşturulamadı: %@", error]);
				return;
			}
		}

		if (![w finish:&error]) {
			fail([NSString stringWithFormat:@"IPA oluşturulamadı: %@", error]);
			return;
		}

		[fm removeItemAtPath:ipaPath error:nil];
		NSError *moveErr = nil;
		if (![fm moveItemAtPath:partPath toPath:ipaPath error:&moveErr]) {
			[fm removeItemAtPath:partPath error:nil];
			fail([NSString stringWithFormat:@"IPA kaydedilemedi: %@", moveErr.localizedDescription]);
			return;
		}
		unsigned long long size = [[fm attributesOfItemAtPath:ipaPath error:nil][NSFileSize] unsignedLongLongValue];
		BSMain(^{ completion([NSURL fileURLWithPath:ipaPath], size, encryption, nil); });
	});
}

@end
