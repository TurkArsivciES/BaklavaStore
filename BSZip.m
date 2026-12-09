#import "BSZip.h"

#pragma mark - CRC32

static uint32_t bs_crc_table[256];

static void BSCRCInit(void)
{
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		for (uint32_t i = 0; i < 256; i++) {
			uint32_t c = i;
			for (int k = 0; k < 8; k++) c = (c & 1) ? (0xEDB88320u ^ (c >> 1)) : (c >> 1);
			bs_crc_table[i] = c;
		}
	});
}

static uint32_t BSCRCUpdate(uint32_t crc, const uint8_t *buf, size_t len)
{
	crc = ~crc;
	for (size_t i = 0; i < len; i++) crc = bs_crc_table[(crc ^ buf[i]) & 0xFF] ^ (crc >> 8);
	return ~crc;
}

#pragma mark - Yardımcılar

static void BSPut16(NSMutableData *d, uint16_t v) { uint8_t b[2] = { v & 0xFF, (v >> 8) & 0xFF }; [d appendBytes:b length:2]; }
static void BSPut32(NSMutableData *d, uint32_t v) { uint8_t b[4] = { v & 0xFF, (v >> 8) & 0xFF, (v >> 16) & 0xFF, (v >> 24) & 0xFF }; [d appendBytes:b length:4]; }
static void BSPut64(NSMutableData *d, uint64_t v) { BSPut32(d, (uint32_t)(v & 0xFFFFFFFFu)); BSPut32(d, (uint32_t)(v >> 32)); }

static const uint64_t kBSMax32 = 0xFFFFFFFFull;
static const uint64_t kBSMax16 = 0xFFFFull;
static const NSUInteger kBSChunk = 1 << 20;   // 1 MB

static void BSDosDateTime(NSDate *date, uint16_t *dosTime, uint16_t *dosDate)
{
	NSCalendar *cal = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
	NSDateComponents *c = [cal components:NSCalendarUnitYear | NSCalendarUnitMonth | NSCalendarUnitDay |
	                                      NSCalendarUnitHour | NSCalendarUnitMinute | NSCalendarUnitSecond
	                             fromDate:date ?: [NSDate date]];
	NSInteger year = MAX(1980, MIN(2107, c.year));
	*dosTime = (uint16_t)((c.hour << 11) | (c.minute << 5) | (c.second / 2));
	*dosDate = (uint16_t)(((year - 1980) << 9) | (c.month << 5) | c.day);
}

#pragma mark - BSZipWriter

@implementation BSZipWriter {
	NSString *_path;
	NSFileHandle *_out;
	NSMutableData *_central;
	NSMutableSet<NSString *> *_dirs;   // eklenen klasör kayıtları
	uint64_t _offset;
	uint64_t _count;
	unsigned long long _done;
	CFAbsoluteTime _lastReport;
}

- (instancetype)initWithPath:(NSString *)zipPath error:(NSString **)errorMessage
{
	if (!(self = [super init])) return nil;
	BSCRCInit();
	NSFileManager *fm = [NSFileManager defaultManager];
	[fm removeItemAtPath:zipPath error:nil];
	[fm createDirectoryAtPath:zipPath.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
	if (![fm createFileAtPath:zipPath contents:nil attributes:nil]) {
		if (errorMessage) *errorMessage = @"Zip dosyası oluşturulamadı.";
		return nil;
	}
	_out = [NSFileHandle fileHandleForWritingAtPath:zipPath];
	if (!_out) {
		if (errorMessage) *errorMessage = @"Zip dosyasına yazılamadı.";
		return nil;
	}
	_path = [zipPath copy];
	_central = [NSMutableData data];
	_dirs = [NSMutableSet set];
	return self;
}

- (void)reportProgress:(BOOL)force
{
	if (!self.progressHandler) return;
	CFAbsoluteTime now = CFAbsoluteTimeGetCurrent();
	if (!force && now - _lastReport < 0.25) return;
	_lastReport = now;
	self.progressHandler(_done, MAX(self.totalBytes, _done));
}

- (BOOL)write:(NSData *)data error:(NSString **)errorMessage
{
	NSError *err = nil;
	if (![_out writeData:data error:&err]) {
		if (errorMessage) *errorMessage = [NSString stringWithFormat:@"Yazılamadı (yer kalmamış olabilir): %@", err.localizedDescription];
		return NO;
	}
	return YES;
}

// Tek bir kaydı (klasör ya da dosya) yazar. Dosyalarda veri ya "in" (dosya) ya da "data" (bellek) üzerinden gelir.
- (BOOL)writeEntry:(NSString *)name isDir:(BOOL)isDir perms:(uint16_t)perms date:(NSDate *)date
              size:(uint64_t)size input:(NSFileHandle *)source data:(NSData *)data error:(NSString **)errorMessage
{
	NSData *nameData = [name dataUsingEncoding:NSUTF8StringEncoding];
	if (nameData.length > kBSMax16) {
		if (errorMessage) *errorMessage = @"Dosya yolu çok uzun.";
		return NO;
	}
	uint16_t dosTime = 0, dosDate = 0;
	BSDosDateTime(date, &dosTime, &dosDate);

	BOOL bigSize = size >= kBSMax32;
	uint64_t localOffset = _offset;
	BOOL bigOffset = localOffset >= kBSMax32;
	uint32_t crc = data ? BSCRCUpdate(0, data.bytes, data.length) : 0;

	// Yerel başlık (CRC dosyalarda veri yazıldıktan sonra geri dönülüp düzeltilir)
	NSMutableData *local = [NSMutableData data];
	BSPut32(local, 0x04034b50);
	BSPut16(local, bigSize ? 45 : 20);           // gereken sürüm (ZIP64 = 4.5)
	BSPut16(local, 0x0800);                      // UTF-8 dosya adı
	BSPut16(local, 0);                           // yöntem: stored
	BSPut16(local, dosTime);
	BSPut16(local, dosDate);
	BSPut32(local, crc);
	BSPut32(local, bigSize ? (uint32_t)kBSMax32 : (uint32_t)size);
	BSPut32(local, bigSize ? (uint32_t)kBSMax32 : (uint32_t)size);
	BSPut16(local, (uint16_t)nameData.length);
	BSPut16(local, bigSize ? 20 : 0);
	[local appendData:nameData];
	if (bigSize) {
		BSPut16(local, 0x0001);
		BSPut16(local, 16);
		BSPut64(local, size);
		BSPut64(local, size);
	}
	if (![self write:local error:errorMessage]) return NO;

	// Veri
	if (data.length) {
		if (![self write:data error:errorMessage]) return NO;
		_done += data.length;
		[self reportProgress:NO];
	} else if (source) {
		uint64_t written = 0;
		while (YES) {
			@autoreleasepool {
				NSError *err = nil;
				NSData *chunk = [source readDataUpToLength:kBSChunk error:&err];
				if (!chunk) {
					if (errorMessage) *errorMessage = [NSString stringWithFormat:@"%@ okunamadı: %@", name.lastPathComponent, err.localizedDescription];
					return NO;
				}
				if (chunk.length == 0) break;
				crc = BSCRCUpdate(crc, chunk.bytes, chunk.length);
				if (![self write:chunk error:errorMessage]) return NO;
				written += chunk.length;
				_done += chunk.length;
				[self reportProgress:NO];
			}
		}
		if (written != size) {
			if (errorMessage) *errorMessage = [NSString stringWithFormat:@"%@ paketlenirken boyutu değişti.", name.lastPathComponent];
			return NO;
		}
		// CRC'yi yerel başlığa yaz
		NSMutableData *crcData = [NSMutableData data];
		BSPut32(crcData, crc);
		NSError *err = nil;
		unsigned long long end = 0;
		if (![_out seekToOffset:localOffset + 14 error:&err] || ![_out writeData:crcData error:&err] ||
		    ![_out seekToEndReturningOffset:&end error:&err]) {
			if (errorMessage) *errorMessage = [NSString stringWithFormat:@"Zip yazılamadı: %@", err.localizedDescription];
			return NO;
		}
	}

	// Merkezi dizin kaydı
	NSMutableData *extra = [NSMutableData data];
	if (bigSize) { BSPut64(extra, size); BSPut64(extra, size); }
	if (bigOffset) BSPut64(extra, localOffset);
	BOOL zip64 = extra.length > 0;
	uint16_t version = zip64 ? 45 : 20;

	BSPut32(_central, 0x02014b50);
	BSPut16(_central, (3 << 8) | version);       // Unix
	BSPut16(_central, version);
	BSPut16(_central, 0x0800);
	BSPut16(_central, 0);
	BSPut16(_central, dosTime);
	BSPut16(_central, dosDate);
	BSPut32(_central, crc);
	BSPut32(_central, bigSize ? (uint32_t)kBSMax32 : (uint32_t)size);
	BSPut32(_central, bigSize ? (uint32_t)kBSMax32 : (uint32_t)size);
	BSPut16(_central, (uint16_t)nameData.length);
	BSPut16(_central, zip64 ? (uint16_t)(extra.length + 4) : 0);
	BSPut16(_central, 0);                        // yorum
	BSPut16(_central, 0);                        // disk no
	BSPut16(_central, 0);                        // iç öznitelikler
	uint32_t mode = (uint32_t)((isDir ? 0040000u : 0100000u) | (perms & 07777u));
	BSPut32(_central, (mode << 16) | (isDir ? 0x10 : 0));
	BSPut32(_central, bigOffset ? (uint32_t)kBSMax32 : (uint32_t)localOffset);
	[_central appendData:nameData];
	if (zip64) {
		BSPut16(_central, 0x0001);
		BSPut16(_central, (uint16_t)extra.length);
		[_central appendData:extra];
	}

	_offset += local.length + size;
	_count++;
	return YES;
}

// "a/b/c" için "a/" ve "a/b/" klasör kayıtlarını (yoksa) ekler
- (BOOL)ensureParentsOf:(NSString *)name error:(NSString **)errorMessage
{
	NSArray<NSString *> *parts = [name componentsSeparatedByString:@"/"];
	NSMutableString *dir = [NSMutableString string];
	for (NSUInteger i = 0; i + 1 < parts.count; i++) {
		if (parts[i].length == 0) continue;
		[dir appendFormat:@"%@/", parts[i]];
		if ([_dirs containsObject:dir]) continue;
		[_dirs addObject:[dir copy]];
		if (![self writeEntry:dir isDir:YES perms:0755 date:nil size:0 input:nil data:nil error:errorMessage]) return NO;
	}
	return YES;
}

- (BOOL)addDirectoryEntry:(NSString *)name attributes:(NSDictionary *)attrs error:(NSString **)errorMessage
{
	NSString *dirName = [name hasSuffix:@"/"] ? name : [name stringByAppendingString:@"/"];
	if (![self ensureParentsOf:dirName error:errorMessage]) return NO;
	if ([_dirs containsObject:dirName]) return YES;
	[_dirs addObject:dirName];
	uint16_t perms = attrs[NSFilePosixPermissions] ? [attrs[NSFilePosixPermissions] unsignedShortValue] : 0755;
	return [self writeEntry:dirName isDir:YES perms:(perms | 0700) date:attrs[NSFileModificationDate] size:0 input:nil data:nil error:errorMessage];
}

- (BOOL)addFile:(NSString *)path as:(NSString *)zipName attributes:(NSDictionary *)attrs error:(NSString **)errorMessage
{
	NSFileHandle *in = [NSFileHandle fileHandleForReadingAtPath:path];
	if (!in) return YES;  // okunamayan dosyayı atla
	if (![self ensureParentsOf:zipName error:errorMessage]) { [in closeFile]; return NO; }
	uint16_t perms = attrs[NSFilePosixPermissions] ? [attrs[NSFilePosixPermissions] unsignedShortValue] : 0644;
	uint64_t size = [attrs[NSFileSize] unsignedLongLongValue];
	BOOL ok = [self writeEntry:zipName isDir:NO perms:(perms | 0400) date:attrs[NSFileModificationDate]
	                      size:size input:in data:nil error:errorMessage];
	[in closeFile];
	return ok;
}

- (BOOL)addFile:(NSString *)path as:(NSString *)zipName error:(NSString **)errorMessage
{
	NSDictionary *attrs = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil];
	if (![attrs[NSFileType] isEqualToString:NSFileTypeRegular]) {
		if (errorMessage) *errorMessage = [NSString stringWithFormat:@"%@ bulunamadı.", path.lastPathComponent];
		return NO;
	}
	return [self addFile:path as:zipName attributes:attrs error:errorMessage];
}

- (BOOL)addData:(NSData *)data as:(NSString *)zipName error:(NSString **)errorMessage
{
	if (![self ensureParentsOf:zipName error:errorMessage]) return NO;
	return [self writeEntry:zipName isDir:NO perms:0644 date:nil size:data.length input:nil data:data ?: [NSData data] error:errorMessage];
}

- (BOOL)addDirectory:(NSString *)dir as:(NSString *)zipName error:(NSString **)errorMessage
{
	NSFileManager *fm = [NSFileManager defaultManager];
	NSDictionary *rootAttrs = [fm attributesOfItemAtPath:dir error:nil];
	if (![rootAttrs[NSFileType] isEqualToString:NSFileTypeDirectory]) {
		if (errorMessage) *errorMessage = [NSString stringWithFormat:@"%@ klasörü bulunamadı.", dir.lastPathComponent];
		return NO;
	}
	if (![self addDirectoryEntry:zipName attributes:rootAttrs error:errorMessage]) return NO;

	NSDirectoryEnumerator *e = [fm enumeratorAtPath:dir];
	for (NSString *rel in e) {
		@autoreleasepool {
			NSString *full = [dir stringByAppendingPathComponent:rel];
			NSDictionary *attrs = [fm attributesOfItemAtPath:full error:nil];  // kısayolları takip etmez
			NSString *type = attrs[NSFileType];
			NSString *name = [zipName stringByAppendingPathComponent:rel];
			if ([type isEqualToString:NSFileTypeDirectory]) {
				if (![self addDirectoryEntry:name attributes:attrs error:errorMessage]) return NO;
			} else if ([type isEqualToString:NSFileTypeRegular]) {
				if (![self addFile:full as:name attributes:attrs error:errorMessage]) return NO;
			}
			// kısayollar, soketler vs. atlanır
		}
	}
	return YES;
}

- (BOOL)finish:(NSString **)errorMessage
{
	uint64_t cdOffset = _offset;
	uint64_t cdSize = _central.length;
	BOOL zip64 = _count >= kBSMax16 || cdSize >= kBSMax32 || cdOffset >= kBSMax32;

	NSMutableData *end = [NSMutableData data];
	if (zip64) {
		uint64_t z64Offset = cdOffset + cdSize;
		// ZIP64 merkezi dizin sonu kaydı
		BSPut32(end, 0x06064b50);
		BSPut64(end, 44);
		BSPut16(end, (3 << 8) | 45);
		BSPut16(end, 45);
		BSPut32(end, 0);
		BSPut32(end, 0);
		BSPut64(end, _count);
		BSPut64(end, _count);
		BSPut64(end, cdSize);
		BSPut64(end, cdOffset);
		// ZIP64 konum göstergesi
		BSPut32(end, 0x07064b50);
		BSPut32(end, 0);
		BSPut64(end, z64Offset);
		BSPut32(end, 1);
	}
	// Merkezi dizin sonu
	BSPut32(end, 0x06054b50);
	BSPut16(end, 0);
	BSPut16(end, 0);
	BSPut16(end, (uint16_t)MIN(_count, kBSMax16));
	BSPut16(end, (uint16_t)MIN(_count, kBSMax16));
	BSPut32(end, (uint32_t)MIN(cdSize, kBSMax32));
	BSPut32(end, (uint32_t)MIN(cdOffset, kBSMax32));
	BSPut16(end, 0);

	if (![self write:_central error:errorMessage] || ![self write:end error:errorMessage]) {
		[self cancel];
		return NO;
	}
	NSError *err = nil;
	if (![_out closeAndReturnError:&err]) {
		if (errorMessage) *errorMessage = err.localizedDescription;
		[[NSFileManager defaultManager] removeItemAtPath:_path error:nil];
		_out = nil;
		return NO;
	}
	_out = nil;
	[self reportProgress:YES];
	return YES;
}

- (void)cancel
{
	if (_out) [_out closeAndReturnError:nil];
	_out = nil;
	[[NSFileManager defaultManager] removeItemAtPath:_path error:nil];
}

@end

#pragma mark - BSZip

@implementation BSZip

+ (BOOL)zipDirectory:(NSString *)dir toFile:(NSString *)zipPath rootName:(NSString *)rootName error:(NSString **)errorMessage
{
	BSZipWriter *w = [[BSZipWriter alloc] initWithPath:zipPath error:errorMessage];
	if (!w) return NO;
	if (![w addDirectory:dir as:rootName error:errorMessage]) { [w cancel]; return NO; }
	return [w finish:errorMessage];
}

@end
