#import "BSiTunesVersions.h"
#import "BSLocalization.h"
#import "BSIPALibrary.h"
#import <dlfcn.h>
#import <objc/runtime.h>
#import "BSRemoteZip.h"
#import "BSZipReader.h"
#import "BSCompat.h"
#import "BSCodeSign.h"
#import <UIKit/UIKit.h>
#import <sys/sysctl.h>

// StoreServices / iTunesStore (gizli). Sınıflar çalışma anında bulunur.
@interface SSMutableURLRequestProperties : NSObject
- (void)setURL:(NSURL *)url;
- (void)setURLBagKey:(NSString *)key;
- (void)setHTTPMethod:(NSString *)method;
- (void)setHTTPBody:(NSData *)body;
- (void)setHTTPHeaders:(NSDictionary *)headers;
- (void)setITunesStoreRequest:(BOOL)value;
- (void)setShouldSendSecureToken:(BOOL)value;
- (void)setShouldAddKBSyncData:(BOOL)value;
- (void)setShouldProcessProtocol:(BOOL)value;
- (void)setShouldSetCookies:(BOOL)value;
- (void)setTimeoutInterval:(double)value;
@end

@interface SSURLConnectionRequest : NSObject
- (instancetype)initWithRequestProperties:(id)properties;
- (void)setSendsResponseForHTTPFailures:(BOOL)value;
- (void)startWithConnectionResponseBlock:(void (^)(id response, NSError *error))block;
@end

@interface SSURLConnectionResponse : NSObject
- (NSData *)bodyData;
- (long long)statusCode;
@end

@interface AMSDevice : NSObject
+ (NSString *)deviceGUID;
@end

@interface SSLockdown : NSObject
+ (instancetype)sharedInstance;
- (CFStringRef)copyDeviceGUID;
@end

@interface ISDevice : NSObject
+ (instancetype)sharedInstance;
- (NSString *)guid;
@end

static NSString *BSMachineModel(void);

#pragma mark - Kod imzası kontrolü (akış hâlinde)

// Tarayıcının sonucunu sürüm bilgisine eklenecek alanlara çevirir (imza bulunamadıysa nil).
static NSDictionary *BSSignatureFields(BSCSScanner *scanner)
{
	BSCodeSignInfo info;
	if (BSCSScannerResult(scanner, &info) != 0) return nil;
	return @{ @"sigChecked": @YES,
	          @"sigModern": @(BSCodeSignIsModern(&info) == 1),
	          @"sigCDVersion": @(info.cdVersion),
	          @"sigEntitlements": @(info.hasEntitlements != 0),
	          @"sigDER": @(info.hasDEREntitlements != 0) };
}

static int BSScannerSink(void *context, const uint8_t *data, size_t length)
{
	BSCSScanner *scanner = context;
	BSCSScannerFeed(scanner, data, length);
	return BSCSScannerFinished(scanner);
}

// Uzaktaki IPA'dan çalıştırılabilir dosyanın sıkıştırılmış verisini indirir, indirirken açar ve imzayı okur.
// İmza dosyanın sonunda olduğu için dosyanın (sıkıştırılmış) tamamı gelir ama hiçbir şey diske yazılmaz.
@interface BSSignatureFetch : NSObject <NSURLSessionDataDelegate>
@property (nonatomic, assign) BSCSScanner *scanner;
@property (nonatomic, assign) BSZipInflater *inflater;   // NULL: sıkıştırmasız (stored)
@property (nonatomic, strong) NSMutableData *headerBuffer;
@property (nonatomic, assign) int64_t headerLength;      // -1: henüz bilinmiyor
@property (nonatomic, assign) uint64_t remaining;        // açılacak sıkıştırılmış bayt
@property (nonatomic, assign) uint64_t compressedSize;
@property (nonatomic, assign) BOOL finished;
@property (nonatomic, assign) BOOL cancelled;
@property (nonatomic, strong) NSURLSession *session;
@property (nonatomic, copy) void (^progress)(long long done, long long total);
@property (nonatomic, copy) void (^completion)(NSDictionary *fields, NSString *problem);
@end

static BSSignatureFetch *BSCurrentSignatureFetch;

@implementation BSSignatureFetch

- (void)startURL:(NSString *)url from:(uint64_t)start to:(uint64_t)end
{
	self.headerLength = -1;
	self.headerBuffer = [NSMutableData data];
	NSOperationQueue *queue = [NSOperationQueue new];
	queue.maxConcurrentOperationCount = 1;
	self.session = [NSURLSession sessionWithConfiguration:[NSURLSessionConfiguration defaultSessionConfiguration] delegate:self delegateQueue:queue];
	NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
	[request setValue:[NSString stringWithFormat:@"bytes=%llu-%llu", start, end] forHTTPHeaderField:@"Range"];
	request.timeoutInterval = 60;   // bekleme süresi (indirme süresi değil)
	[[self.session dataTaskWithRequest:request] resume];
}

- (void)feed:(const uint8_t *)bytes length:(size_t)length
{
	if (self.finished || length == 0) return;
	if (length > self.remaining) length = (size_t)self.remaining;
	self.remaining -= length;
	BOOL done = NO;
	if (self.inflater) {
		int r = BSZipInflaterFeed(self.inflater, bytes, length, BSScannerSink, self.scanner);
		if (r != 0) done = YES;
	} else {
		BSCSScannerFeed(self.scanner, bytes, length);
		done = BSCSScannerFinished(self.scanner);
	}
	if (self.remaining == 0) done = YES;
	if (done) [self finishWithProblem:nil];
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveResponse:(NSURLResponse *)response completionHandler:(void (^)(NSURLSessionResponseDisposition))completionHandler
{
	NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)response).statusCode : 0;
	if (status != 206) {
		completionHandler(NSURLSessionResponseCancel);
		[self finishWithProblem:BSLF(@"Apple's file server returned an error (HTTP %ld).", (long)status)];
		return;
	}
	completionHandler(NSURLSessionResponseAllow);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data
{
	[data enumerateByteRangesUsingBlock:^(const void *bytes, NSRange range, BOOL *stop) {
		if (self.finished) { *stop = YES; return; }
		const uint8_t *p = bytes;
		size_t n = range.length;
		if (self.headerLength < 0) {
			// Önce zip'in yerel başlığı gelir (ad + ek alan); verinin nerede başladığı ondan anlaşılır.
			[self.headerBuffer appendBytes:p length:n];
			if (self.headerBuffer.length < 30) return;
			int64_t hl = BSRZLocalHeaderLength(self.headerBuffer.bytes, self.headerBuffer.length);
			if (hl < 0) { [self finishWithProblem:BSL(@"This version's package couldn't be read.")]; *stop = YES; return; }
			if ((int64_t)self.headerBuffer.length < hl) return;
			self.headerLength = hl;
			NSData *rest = [self.headerBuffer subdataWithRange:NSMakeRange((NSUInteger)hl, self.headerBuffer.length - (NSUInteger)hl)];
			self.headerBuffer = nil;
			[self feed:rest.bytes length:rest.length];
		} else {
			[self feed:p length:n];
		}
	}];
	if (self.progress && !self.finished) {
		long long done = (long long)(self.compressedSize - self.remaining);
		void (^progress)(long long, long long) = self.progress;
		long long total = (long long)self.compressedSize;
		dispatch_async(dispatch_get_main_queue(), ^{ progress(done, total); });
	}
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error
{
	if (self.finished) return;
	if (self.cancelled) { [self finishWithProblem:nil]; return; }
	[self finishWithProblem:error ? BSL(@"Couldn't connect to Apple's file server.") : nil];
}

- (void)finishWithProblem:(NSString *)problem
{
	if (self.finished) return;
	self.finished = YES;
	NSDictionary *fields = (problem || self.cancelled) ? nil : BSSignatureFields(self.scanner);
	if (!fields && !problem && !self.cancelled) problem = BSL(@"The code signature couldn't be read.");
	BSCSScannerFree(self.scanner); self.scanner = NULL;
	BSZipInflaterFree(self.inflater); self.inflater = NULL;
	[self.session invalidateAndCancel];   // oturum temsilciyi bırakır
	void (^completion)(NSDictionary *, NSString *) = self.completion;
	BOOL cancelled = self.cancelled;
	self.completion = nil;
	self.progress = nil;
	dispatch_async(dispatch_get_main_queue(), ^{
		if (BSCurrentSignatureFetch == self) BSCurrentSignatureFetch = nil;
		// İptal edildiyse ikisi de nil
		if (completion) completion(fields, cancelled ? nil : problem);
	});
}

@end

@implementation BSiTunesVersions

#pragma mark - Günlük

// Günlüğe yazma sırası: tüm yazmalar ve okumalar aynı sıradan geçer.
static dispatch_queue_t BSLogQueue(void)
{
	static dispatch_queue_t queue;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ queue = dispatch_queue_create("BaklavaStore.log", DISPATCH_QUEUE_SERIAL); });
	return queue;
}

+ (NSString *)prepareLogForSharing
{
	__block NSString *result = nil;
	dispatch_sync(BSLogQueue(), ^{
		NSData *log = [NSData dataWithContentsOfFile:[self logPath]];
		NSDictionary *bundle = [NSBundle mainBundle].infoDictionary;
		NSMutableString *header = [NSMutableString string];
		[header appendFormat:@"BaklavaStore %@ (%@)\n", bundle[@"CFBundleShortVersionString"] ?: @"?", bundle[@"CFBundleVersion"] ?: @"?"];
		[header appendFormat:@"iOS %@ · %@ · %@\n", [UIDevice currentDevice].systemVersion, BSMachineModel(),
		                    [UIDevice currentDevice].userInterfaceIdiom == UIUserInterfaceIdiomPad ? @"iPad" : @"iPhone"];
		[header appendFormat:@"%@: %@\n\n", BSL(@"Shared"), [NSISO8601DateFormatter stringFromDate:[NSDate date] timeZone:[NSTimeZone localTimeZone] formatOptions:NSISO8601DateFormatWithInternetDateTime]];
		NSMutableData *data = [[header dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
		if (log.length) [data appendData:log];
		else [data appendData:[BSL(@"(The log is empty.)") dataUsingEncoding:NSUTF8StringEncoding]];
		NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:@"BaklavaStore-log.txt"];
		if ([data writeToFile:path atomically:YES]) result = path;
	});
	return result;
}

+ (void)clearLog
{
	dispatch_sync(BSLogQueue(), ^{
		[[NSFileManager defaultManager] removeItemAtPath:[self logPath] error:nil];
	});
}

+ (NSString *)logPath
{
	// IPA Kütüphanesi ile aynı klasör: Documents/BaklavaStore
	NSString *folder = [BSIPALibrary directory].stringByDeletingLastPathComponent;
	NSString *path = [folder stringByAppendingPathComponent:@"BaklavaStore-log.txt"];
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		// 1.5 öncesi adı itunes-log.txt idi: eski kayıtlar kaybolmasın diye yeni adla taşınır.
		NSString *old = [folder stringByAppendingPathComponent:@"itunes-log.txt"];
		NSFileManager *fm = [NSFileManager defaultManager];
		if (![fm fileExistsAtPath:old]) return;
		if (![fm fileExistsAtPath:path]) [fm moveItemAtPath:old toPath:path error:nil];
		else [fm removeItemAtPath:old error:nil];
	});
	return path;
}

+ (void)log:(NSString *)format, ...
{
	va_list args;
	va_start(args, format);
	NSString *line = [[NSString alloc] initWithFormat:format arguments:args];
	va_end(args);

	static NSDateFormatter *formatter;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		formatter = [NSDateFormatter new];
		formatter.dateFormat = @"yyyy-MM-dd HH:mm:ss";
	});
	dispatch_queue_t queue = BSLogQueue();
	NSString *stamped = [NSString stringWithFormat:@"[%@] %@\n", [formatter stringFromDate:[NSDate date]], line];
	dispatch_async(queue, ^{
		NSString *path = [self logPath];
		NSFileManager *fm = [NSFileManager defaultManager];
		[fm createDirectoryAtPath:path.stringByDeletingLastPathComponent withIntermediateDirectories:YES attributes:nil error:nil];
		// Dosya çok büyümesin: 256 KB'yi geçerse sadece son 128 KB kalsın (hatanın olduğu son kayıtlar kaybolmasın).
		unsigned long long fileSize = [[fm attributesOfItemAtPath:path error:nil] fileSize];
		if (fileSize > 256 * 1024) {
			NSFileHandle *reader = [NSFileHandle fileHandleForReadingAtPath:path];
			[reader seekToFileOffset:fileSize - 128 * 1024];
			NSData *rest = [reader readDataToEndOfFile];
			[reader closeFile];
			// Yarım kalan ilk satırı at
			NSRange newline = [rest rangeOfData:[NSData dataWithBytes:"\n" length:1] options:0 range:NSMakeRange(0, rest.length)];
			if (newline.location != NSNotFound) rest = [rest subdataWithRange:NSMakeRange(NSMaxRange(newline), rest.length - NSMaxRange(newline))];
			NSMutableData *trimmed = [[@"[…eski kayıtlar silindi…]\n" dataUsingEncoding:NSUTF8StringEncoding] mutableCopy];
			[trimmed appendData:rest];
			[trimmed writeToFile:path atomically:YES];
		}
		if (![fm fileExistsAtPath:path]) [fm createFileAtPath:path contents:nil attributes:nil];
		NSFileHandle *handle = [NSFileHandle fileHandleForWritingAtPath:path];
		[handle seekToEndOfFile];
		[handle writeData:[stamped dataUsingEncoding:NSUTF8StringEncoding]];
		[handle closeFile];
	});
}

#pragma mark - Hazırlık

+ (BOOL)loadFrameworks
{
	if (!NSClassFromString(@"SSURLConnectionRequest"))
		dlopen("/System/Library/PrivateFrameworks/StoreServices.framework/StoreServices", RTLD_NOW);
	if (!NSClassFromString(@"ISDevice"))
		dlopen("/System/Library/PrivateFrameworks/iTunesStore.framework/iTunesStore", RTLD_NOW);
	return NSClassFromString(@"SSURLConnectionRequest") && NSClassFromString(@"SSMutableURLRequestProperties");
}

// Teşhis: App Store kütüphanelerinde adında "guid" geçen metodları ve ayar dosyalarındaki
// GUID anahtarlarını günlüğe yazar. Uygulama her açıldığında bir kez çalışır.
+ (void)logGUIDDiagnostics
{
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		NSArray *images = @[
			@"/System/Library/PrivateFrameworks/AppleMediaServices.framework/AppleMediaServices",
			@"/System/Library/PrivateFrameworks/StoreServices.framework/StoreServices",
			@"/System/Library/PrivateFrameworks/iTunesStore.framework/iTunesStore",
			@"/System/Library/PrivateFrameworks/AppStoreDaemon.framework/AppStoreDaemon",
		];
		for (NSString *image in images) {
			void *handle = dlopen(image.fileSystemRepresentation, RTLD_NOW);
			if (!handle) { [self log:@"teşhis: %@ yüklenemedi", image.lastPathComponent]; continue; }
			unsigned int classCount = 0;
			const char **names = objc_copyClassNamesForImage(image.fileSystemRepresentation, &classCount);
			NSMutableArray *found = [NSMutableArray array];
			for (unsigned int c = 0; c < classCount; c++) {
				Class cls = objc_getClass(names[c]);
				if (!cls) continue;
				for (int meta = 0; meta < 2; meta++) {
					Class target = meta ? object_getClass(cls) : cls;
					unsigned int methodCount = 0;
					Method *methods = class_copyMethodList(target, &methodCount);
					for (unsigned int m = 0; m < methodCount; m++) {
						NSString *sel = NSStringFromSelector(method_getName(methods[m]));
						if ([sel rangeOfString:@"guid" options:NSCaseInsensitiveSearch].location != NSNotFound)
							[found addObject:[NSString stringWithFormat:@"%c[%s %@]", meta ? '+' : '-', names[c], sel]];
					}
					free(methods);
				}
			}
			free(names);
			[self log:@"teşhis: %@ (%u sınıf): %@", image.lastPathComponent, classCount,
			          found.count ? [found componentsJoinedByString:@" "] : @"(guid metodu yok)"];
		}
		// Ayar dosyalarındaki GUID anahtarları (değerin sadece uzunluğu ve ilk 4 karakteri yazılır)
		NSString *prefs = @"/var/mobile/Library/Preferences";
		for (NSString *file in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:prefs error:nil]) {
			if (![file hasPrefix:@"com.apple."] || ![file hasSuffix:@".plist"]) continue;
			NSString *lower = file.lowercaseString;
			if ([lower rangeOfString:@"store"].location == NSNotFound && [lower rangeOfString:@"media"].location == NSNotFound &&
			    [lower rangeOfString:@"itunes"].location == NSNotFound && [lower rangeOfString:@"ams"].location == NSNotFound) continue;
			NSDictionary *plist = [NSDictionary dictionaryWithContentsOfFile:[prefs stringByAppendingPathComponent:file]];
			[plist enumerateKeysAndObjectsUsingBlock:^(NSString *key, id value, BOOL *stop) {
				if (![key isKindOfClass:[NSString class]] || [key rangeOfString:@"guid" options:NSCaseInsensitiveSearch].location == NSNotFound) return;
				NSString *text = [value description];
				[self log:@"teşhis: %@ -> %@ = %@… (%lu karakter)", file, key, text.length > 4 ? [text substringToIndex:4] : text, (unsigned long)text.length];
			}];
		}
	});
}

// App Store'un bu cihaz için kullandığı GUID. Apple, isteğin GUID'inin hesaba kayıtlı cihazla eşleşmesini bekler.
// source: GUID'in nereden alındığı (günlük için)
// GUID'e benzeyen geçerli bir metin mi?
static NSString *BSValidGUID(id value)
{
	if (![value isKindOfClass:[NSString class]]) return nil;
	NSString *text = [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	if (text.length < 12) return nil;
	// "00000000-0000..." gibi tamamen sıfır olan değerler geçersiz
	NSString *digits = [[text stringByReplacingOccurrencesOfString:@"-" withString:@""] stringByReplacingOccurrencesOfString:@"0" withString:@""];
	return digits.length ? text : nil;
}

+ (NSString *)deviceGUID
{
	NSString *source = nil;
	return [self deviceGUID:&source];
}

+ (NSString *)deviceGUID:(NSString **)source
{
	// 1) App Store servisinin (appstored) ayar dosyası: ArcadeDeviceGUID = cihazın UDID'si
	for (NSString *path in @[@"/var/mobile/Library/Preferences/com.apple.appstored.plist",
	                         @"/var/mobile/Library/Preferences/com.apple.itunesstored.plist"]) {
		NSDictionary *prefs = [NSDictionary dictionaryWithContentsOfFile:path];
		for (NSString *key in @[@"ArcadeDeviceGUID", @"DeviceGUID", @"GUID", @"guid"]) {
			NSString *guid = BSValidGUID(prefs[key]);
			if (guid) { *source = [NSString stringWithFormat:@"%@ (%@)", path.lastPathComponent, key]; return guid; }
		}
	}
	[self log:@"GUID: ayar dosyalarında bulunamadı"];

	// 2) MobileGestalt: UniqueDeviceID (UDID)
	void *mg = dlopen("/usr/lib/libMobileGestalt.dylib", RTLD_NOW);
	CFTypeRef (*MGCopyAnswer)(CFStringRef) = mg ? (CFTypeRef (*)(CFStringRef))dlsym(mg, "MGCopyAnswer") : NULL;
	if (MGCopyAnswer) {
		id udid = CFBridgingRelease(MGCopyAnswer(CFSTR("UniqueDeviceID")));
		NSString *guid = BSValidGUID(udid);
		if (guid) { *source = @"MobileGestalt UniqueDeviceID"; return guid; }
		[self log:@"GUID: MobileGestalt boş döndü (yetki gerekebilir)"];
	}

	// 3) AppleMediaServices
	if (!NSClassFromString(@"AMSDevice"))
		dlopen("/System/Library/PrivateFrameworks/AppleMediaServices.framework/AppleMediaServices", RTLD_NOW);
	Class ams = NSClassFromString(@"AMSDevice");
	if ([ams respondsToSelector:@selector(deviceGUID)]) {
		id value = [ams deviceGUID];
		NSString *guid = BSValidGUID(value);
		if (guid) { *source = @"AMSDevice"; return guid; }
		[self log:@"GUID: AMSDevice -> %@", value ? NSStringFromClass([value class]) : @"nil"];
	}
	// 4) iTunesStore
	Class deviceClass = NSClassFromString(@"ISDevice");
	if ([deviceClass respondsToSelector:@selector(sharedInstance)]) {
		id device = [deviceClass sharedInstance];
		id value = [device respondsToSelector:@selector(guid)] ? [device guid] : nil;
		NSString *guid = BSValidGUID(value);
		if (guid) { *source = @"ISDevice"; return guid; }
		[self log:@"GUID: ISDevice -> %@", device ? (value ? NSStringFromClass([value class]) : @"nil") : @"sharedInstance nil"];
	}
	// 5) StoreServices lockdown
	Class lockdownClass = NSClassFromString(@"SSLockdown");
	id lockdown = [lockdownClass respondsToSelector:@selector(sharedInstance)] ? [lockdownClass sharedInstance] : nil;
	if ([lockdown respondsToSelector:@selector(copyDeviceGUID)]) {
		CFStringRef (*copyGUID)(id, SEL) = (CFStringRef (*)(id, SEL))[lockdown methodForSelector:@selector(copyDeviceGUID)];
		NSString *guid = BSValidGUID(CFBridgingRelease(copyGUID(lockdown, @selector(copyDeviceGUID))));
		if (guid) { *source = @"SSLockdown"; return guid; }
		[self log:@"GUID: SSLockdown boş döndü"];
	} else {
		[self log:@"GUID: SSLockdown %@", lockdown ? @"copyDeviceGUID yok" : @"sharedInstance nil"];
	}

	// Bulunamazsa cihaza özgü bir değer (doğru cihaz GUID'i değildir; Apple reddedebilir)
	*source = @"yedek (identifierForVendor)";
	NSString *vendor = [UIDevice currentDevice].identifierForVendor.UUIDString ?: @"BAKLAVASTORE000";
	NSString *hex = [[vendor stringByReplacingOccurrencesOfString:@"-" withString:@""] uppercaseString];
	return hex.length > 12 ? [hex substringToIndex:12] : hex;
}

#pragma mark - İstek

typedef void (^BSAttemptCompletion)(NSDictionary *plist, NSString *problem);

// headers içinde bu anahtar varsa cevap çözülmez: {kBSRawResponseKey: NSData, @"status": NSNumber} olarak verilir.
static NSString *const kBSRawResponseKey = @"BS-Raw-Response";
// headers içinde bu anahtar varsa istek bu yöntemle (ör. GET) gönderilir; başlık olarak gitmez.
static NSString *const kBSMethodKey = @"BS-HTTP-Method";

// Tek bir deneme: properties hazırlanır, itunesstored'a gönderilir, cevap plist olarak döner.
+ (void)sendAttempt:(NSString *)name configure:(void (^)(SSMutableURLRequestProperties *p))configure body:(NSData *)body completion:(BSAttemptCompletion)completion
{
	[self sendAttempt:name configure:configure headers:nil body:body completion:completion];
}

// headers: isteğe eklenecek başlıklar (ör. taklit edilen User-Agent)
+ (void)sendAttempt:(NSString *)name configure:(void (^)(SSMutableURLRequestProperties *p))configure headers:(NSDictionary *)extraHeaders body:(NSData *)body completion:(BSAttemptCompletion)completion
{
	BOOL wantsRaw = extraHeaders[kBSRawResponseKey] != nil;
	SSMutableURLRequestProperties *properties = [[NSClassFromString(@"SSMutableURLRequestProperties") alloc] init];
	@try {
		configure(properties);
		NSString *method = [extraHeaders[kBSMethodKey] isKindOfClass:[NSString class]] ? extraHeaders[kBSMethodKey] : @"POST";
		[properties setHTTPMethod:method];
		if (![method isEqualToString:@"GET"]) [properties setHTTPBody:body];
		NSMutableDictionary *headers = [NSMutableDictionary dictionaryWithObject:@"application/x-apple-plist" forKey:@"Content-Type"];
		if (extraHeaders.count) [headers addEntriesFromDictionary:extraHeaders];
		[headers removeObjectForKey:kBSRawResponseKey];   // gönderilmez; sadece cevabın ham verilmesini ister
		[headers removeObjectForKey:kBSMethodKey];
		[properties setHTTPHeaders:headers];
		[properties setITunesStoreRequest:YES];
		[properties setShouldSendSecureToken:YES];      // hesap anahtarı (X-Token)
		[properties setShouldAddKBSyncData:YES];        // kbsync: indirme isteklerinde gerekli
		[properties setShouldProcessProtocol:NO];       // cevabı App Store işlemesin: indirme/pencere yok
		[properties setShouldSetCookies:YES];
		[properties setTimeoutInterval:20];
	} @catch (NSException *e) {
		[self log:@"%@: istek hazırlanamadı: %@", name, e.reason];
		completion(nil, BSLF(@"Couldn't prepare the request (%@).", e.reason));
		return;
	}

	SSURLConnectionRequest *request = [[NSClassFromString(@"SSURLConnectionRequest") alloc] initWithRequestProperties:properties];
	if (![request respondsToSelector:@selector(startWithConnectionResponseBlock:)]) {
		[self log:@"%@: startWithConnectionResponseBlock yok", name];
		completion(nil, BSL(@"This iOS version doesn't support the request."));
		return;
	}
	if ([request respondsToSelector:@selector(setSendsResponseForHTTPFailures:)]) [request setSendsResponseForHTTPFailures:YES];

	[self log:@"%@: gönderiliyor", name];
	__block BOOL finished = NO;
	void (^finish)(NSDictionary *, NSString *) = ^(NSDictionary *plist, NSString *problem) {
		@synchronized (self) {
			if (finished) return;
			finished = YES;
		}
		completion(plist, problem);
	};
	// Cevap hiç gelmezse takılı kalmasın.
	dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(25 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
		if (!finished) [self log:@"%@: zaman aşımı", name];
		finish(nil, BSL(@"The App Store service didn't answer in time."));
	});

	@try {
		[request startWithConnectionResponseBlock:^(id response, NSError *error) {
			if (error) {
				[self log:@"%@: hata %@ (%ld) %@", name, error.domain, (long)error.code, error.localizedDescription];
				finish(nil, error.localizedDescription);
				return;
			}
			long long status = [response respondsToSelector:@selector(statusCode)] ? [response statusCode] : -1;
			NSData *data = [response respondsToSelector:@selector(bodyData)] ? [response bodyData] : nil;
			[self log:@"%@: HTTP %lld, %lu bayt", name, status, (unsigned long)data.length];
			if (wantsRaw) { finish(@{kBSRawResponseKey: data ?: [NSData data], @"status": @(status)}, nil); return; }
			if (status != 200 && data.length) {
				NSString *preview = [[NSString alloc] initWithData:[data subdataWithRange:NSMakeRange(0, MIN(data.length, (NSUInteger)400))] encoding:NSUTF8StringEncoding];
				[self log:@"%@: cevabın başı: %@", name, preview ?: @"(metin değil)"];
			}
			id plist = data.length ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil] : nil;
			// Bazı adresler (satın alma geçmişi gibi) plist yerine JSON döndürür.
			if (![plist isKindOfClass:[NSDictionary class]] && data.length) {
				id json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
				if ([json isKindOfClass:[NSDictionary class]]) plist = json;
			}
			if (![plist isKindOfClass:[NSDictionary class]]) {
				NSString *preview = data.length ? [[NSString alloc] initWithData:[data subdataWithRange:NSMakeRange(0, MIN(data.length, (NSUInteger)600))] encoding:NSUTF8StringEncoding] : @"(boş)";
				[self log:@"%@: cevap plist değil: %@", name, preview ?: @"(okunamadı)"];
				finish(nil, BSLF(@"Unexpected answer from the App Store (HTTP %lld).", status));
				return;
			}
			finish(plist, nil);
		}];
	} @catch (NSException *e) {
		[self log:@"%@: başlatılamadı: %@", name, e.reason];
		finish(nil, e.reason);
	}
}

+ (void)sendStoreRequest:(NSString *)name URL:(NSURL *)url method:(NSString *)method headers:(NSDictionary *)headers body:(NSData *)body
              completion:(void (^)(NSInteger, NSData *, NSString *))completion
{
	if (![self loadFrameworks]) {
		dispatch_async(dispatch_get_main_queue(), ^{ completion(0, nil, BSL(@"This iOS version doesn't support the request.")); });
		return;
	}
	NSMutableDictionary *all = [NSMutableDictionary dictionaryWithDictionary:headers ?: @{}];
	all[kBSRawResponseKey] = @"1";
	all[kBSMethodKey] = method.length ? method : @"GET";
	[self sendAttempt:name configure:^(SSMutableURLRequestProperties *p) { [p setURL:url]; } headers:all body:body completion:^(NSDictionary *plist, NSString *problem) {
		NSData *data = [plist[kBSRawResponseKey] isKindOfClass:[NSData class]] ? plist[kBSRawResponseKey] : nil;
		NSInteger status = [plist[@"status"] integerValue];
		if (data.length) {
			NSString *preview = [[NSString alloc] initWithData:[data subdataWithRange:NSMakeRange(0, MIN(data.length, (NSUInteger)800))] encoding:NSUTF8StringEncoding];
			[self log:@"%@: cevap: %@", name, preview ?: @"(metin değil)"];
		}
		dispatch_async(dispatch_get_main_queue(), ^{ completion(status, data, problem); });
	}];
}

// Cevaptan sürüm listesi; yoksa nedenini döndürür.
+ (NSArray<NSNumber *> *)versionIdsFromPlist:(NSDictionary *)plist name:(NSString *)name latest:(NSString **)latest latestId:(long long *)latestId problem:(NSString **)problem
{
	NSString *failure = [plist[@"failureType"] description];
	NSString *message = [plist[@"customerMessage"] isKindOfClass:[NSString class]] ? plist[@"customerMessage"] : nil;
	NSArray *songs = [plist[@"songList"] isKindOfClass:[NSArray class]] ? plist[@"songList"] : nil;
	NSDictionary *item = [songs.firstObject isKindOfClass:[NSDictionary class]] ? songs.firstObject : nil;
	NSDictionary *meta = [item[@"metadata"] isKindOfClass:[NSDictionary class]] ? item[@"metadata"] : nil;
	[self log:@"%@: failureType=%@ customerMessage=%@ songList=%lu anahtarlar=%@", name, failure ?: @"-", message ?: @"-",
	          (unsigned long)songs.count, [[plist.allKeys sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@","]];

	NSMutableArray *ids = [NSMutableArray array];
	NSArray *raw = [meta[@"softwareVersionExternalIdentifiers"] isKindOfClass:[NSArray class]] ? meta[@"softwareVersionExternalIdentifiers"] : nil;
	for (id value in raw) {
		long long n = [value respondsToSelector:@selector(longLongValue)] ? [value longLongValue] : 0;
		if (n > 0) [ids addObject:@(n)];
	}
	if (ids.count) {
		if (latest && [meta[@"bundleShortVersionString"] isKindOfClass:[NSString class]]) *latest = meta[@"bundleShortVersionString"];
		if (latestId && [meta[@"softwareVersionExternalIdentifier"] respondsToSelector:@selector(longLongValue)]) *latestId = [meta[@"softwareVersionExternalIdentifier"] longLongValue];
		[self log:@"%@: %lu sürüm ID'si alındı", name, (unsigned long)ids.count];
		return ids;
	}
	if ([failure isEqualToString:@"9610"]) *problem = BSL(@"This Apple ID doesn't own this app yet. Download it once from the App Store, then try again.");
	else if ([failure isEqualToString:@"2034"] || [failure isEqualToString:@"2042"]) *problem = BSL(@"Sign in to the App Store on this device first.");
	else if ([failure isEqualToString:@"5002"]) *problem = BSL(@"Apple didn't accept the request from this device (error 5002). Open the App Store once, then try again.");
	else if (message.length) *problem = message;
	else *problem = failure.length ? BSLF(@"The App Store returned error %@.", failure) : BSL(@"The App Store didn't return a version list.");
	return nil;
}

// Denemeleri sırayla çalıştırır; ilk başarılı listede durur.
+ (void)runAttempts:(NSArray *)attempts index:(NSUInteger)index body:(NSData *)body firstProblem:(NSString *)firstProblem
               done:(void (^)(NSArray *, NSString *, long long, NSString *))done
{
	if (index >= attempts.count) { done(nil, nil, 0, firstProblem ?: BSL(@"The App Store didn't return a version list.")); return; }
	NSString *name = attempts[index][0];
	void (^configure)(SSMutableURLRequestProperties *) = attempts[index][1];
	[self sendAttempt:name configure:configure body:body completion:^(NSDictionary *plist, NSString *problem) {
		NSString *latest = nil; long long latestId = 0; NSString *reason = problem;
		NSArray *ids = plist ? [self versionIdsFromPlist:plist name:name latest:&latest latestId:&latestId problem:&reason] : nil;
		if (ids) { done(ids, latest, latestId, nil); return; }
		[self runAttempts:attempts index:index + 1 body:body firstProblem:firstProblem ?: reason done:done];
	}];
}

// GUID bir kez bulunur ve saklanır.
+ (NSString *)cachedGUID
{
	static NSString *guid;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		NSString *source = nil;
		guid = [self deviceGUID:&source];
		[self log:@"GUID: %@… (%lu karakter, kaynak: %@)", guid.length > 4 ? [guid substringToIndex:4] : guid, (unsigned long)guid.length, source];
	});
	return guid;
}

+ (NSData *)bodyForAppId:(long long)appId versionId:(long long)versionId guid:(NSString *)guid
{
	NSMutableDictionary *payload = [@{@"creditDisplay": @"", @"guid": guid,
	                                  @"salableAdamId": [NSString stringWithFormat:@"%lld", appId], @"serialNumber": @"0"} mutableCopy];
	if (versionId > 0) payload[@"externalVersionId"] = [NSString stringWithFormat:@"%lld", versionId];
	return [NSPropertyListSerialization dataWithPropertyList:payload format:NSPropertyListXMLFormat_v1_0 options:0 error:nil];
}

// Apple, sürüm listesini isteyen cihazın iOS sürümüne göre kısaltıyor: eski iOS'tan gelen istekte
// liste o cihazla uyumlu son sürümde bitiyor. Yeni sürümleri de görmek için liste bir kez de
// daha yeni bir iOS'un App Store'u gibi istenir (AppStoreTroller'ın yaptığı gibi) ve iki liste birleştirilir.
static NSString *const kBSSpoofedOS = @"26.2";
static NSString *const kBSSpoofedBuild = @"23C55";

static NSString *BSMachineModel(void)
{
	char machine[64] = {0};
	size_t size = sizeof(machine) - 1;
	if (sysctlbyname("hw.machine", machine, &size, NULL, 0) != 0 || !machine[0]) return [UIDevice currentDevice].model;
	return [NSString stringWithUTF8String:machine];
}

// App Store servisinin kendi User-Agent'ı (StoreServices). Bulunamazsa nil.
static NSString *BSSystemStoreUserAgent(void)
{
	NSString *(*defaultAgent)(void) = (NSString *(*)(void))dlsym(RTLD_DEFAULT, "SSVDefaultUserAgent");
	if (!defaultAgent) return nil;
	@try {
		id agent = defaultAgent();
		return [agent isKindOfClass:[NSString class]] && [agent length] ? agent : nil;
	} @catch (NSException *e) { return nil; }
}

+ (NSDictionary *)newerOSHeaders
{
	static NSDictionary *headers;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		// Mümkünse gerçek başlık kullanılır ve sadece iOS sürümü ile build numarası değiştirilir:
		// başlığın geri kalanı cihazınkiyle aynı kalınca Apple'ın oturum kontrolüne takılmaz.
		NSString *agent = BSSystemStoreUserAgent();
		NSString *source = @"StoreServices";
		if (agent) {
			NSRegularExpression *os = [NSRegularExpression regularExpressionWithPattern:@"iOS/[0-9.]+" options:0 error:nil];
			NSRegularExpression *build = [NSRegularExpression regularExpressionWithPattern:@"build/[0-9A-Za-z]+" options:0 error:nil];
			NSString *changed = [os stringByReplacingMatchesInString:agent options:0 range:NSMakeRange(0, agent.length) withTemplate:[@"iOS/" stringByAppendingString:kBSSpoofedOS]];
			changed = [build stringByReplacingMatchesInString:changed options:0 range:NSMakeRange(0, changed.length) withTemplate:[@"build/" stringByAppendingString:kBSSpoofedBuild]];
			if ([changed isEqualToString:agent]) agent = nil;   // içinde iOS sürümü yoksa işe yaramaz
			else agent = changed;
		}
		if (!agent) {
			source = @"elle";
			agent = [NSString stringWithFormat:@"AppStore/3.0 iOS/%@ model/%@ build/%@ (%d; dt:0) AMS/1",
			         kBSSpoofedOS, BSMachineModel(), kBSSpoofedBuild,
			         [UIDevice currentDevice].userInterfaceIdiom == UIUserInterfaceIdiomPad ? 5 : 4];
		}
		[self log:@"yeni iOS User-Agent (%@): %@", source, agent];
		headers = @{@"User-Agent": agent};
	});
	return headers;
}

// Sadece "yeni iOS gibi" istenen listede gelen sürümler (uygulama ID'sine göre).
static NSMutableDictionary<NSNumber *, NSSet<NSNumber *> *> *BSNewerOnlyVersions;

+ (BOOL)isNewerOSOnlyVersion:(long long)versionId appId:(long long)appId
{
	@synchronized (self) { return [BSNewerOnlyVersions[@(appId)] containsObject:@(versionId)]; }
}

+ (void)fetchVersionIdsForAppId:(long long)appId completion:(void (^)(NSArray<NSNumber *> *, NSString *, long long, NSString *))completion
{
	void (^done)(NSArray *, NSString *, long long, NSString *) = ^(NSArray *ids, NSString *latest, long long latestId, NSString *problem) {
		dispatch_async(dispatch_get_main_queue(), ^{ completion(ids, latest, latestId, problem); });
	};
	if (appId <= 0) { done(nil, nil, 0, BSL(@"Invalid app ID.")); return; }

	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		if (![self loadFrameworks]) {
			[self log:@"StoreServices yüklenemedi"];
			done(nil, nil, 0, BSL(@"Couldn't load StoreServices."));
			return;
		}
		// Teşhis gerekirse: [self logGUIDDiagnostics];
		NSString *guid = [self cachedGUID];
		[self log:@"--- Uygulama %lld için iTunes sürüm listesi (iOS %@)", appId, [UIDevice currentDevice].systemVersion];
		NSData *body = [self bodyForAppId:appId versionId:0 guid:guid];

		// Denemeler sırayla, ilk başarılı olanda durulur. Cihazda çalışan volumeStore önce;
		// App Store'un yeniden indirme adresi (şimdilik HTTP 500 veriyor) yedek olarak kalır.
		NSString *volumeURL = [NSString stringWithFormat:@"https://buy.itunes.apple.com/WebObjects/MZFinance.woa/wa/volumeStoreDownloadProduct?guid=%@", guid];
		NSString *redownloadURL = [NSString stringWithFormat:@"https://downloaddispatch.itunes.apple.com/r/redownload?guid=%@", guid];
		NSArray *attempts = @[
			@[@"volumeStore", [^(SSMutableURLRequestProperties *p) { [p setURL:[NSURL URLWithString:volumeURL]]; } copy]],
			@[@"redownload", [^(SSMutableURLRequestProperties *p) { [p setURL:[NSURL URLWithString:redownloadURL]]; } copy]],
		];
		[self runAttempts:attempts index:0 body:body firstProblem:nil done:^(NSArray *ids, NSString *latest, long long latestId, NSString *problem) {
			if (!ids.count) { done(ids, latest, latestId, problem); return; }
			// Bu cihaz zaten yeniyse taklide gerek yok.
			if ([[UIDevice currentDevice].systemVersion compare:kBSSpoofedOS options:NSNumericSearch] != NSOrderedAscending) { done(ids, latest, latestId, nil); return; }
			NSString *name = [NSString stringWithFormat:@"volumeStore (iOS %@ gibi)", kBSSpoofedOS];
			[self sendAttempt:name configure:^(SSMutableURLRequestProperties *p) { [p setURL:[NSURL URLWithString:volumeURL]]; }
			          headers:[self newerOSHeaders] body:body completion:^(NSDictionary *plist, NSString *spoofProblem) {
				NSString *newLatest = nil; long long newLatestId = 0; NSString *reason = nil;
				NSArray *more = plist ? [self versionIdsFromPlist:plist name:name latest:&newLatest latestId:&newLatestId problem:&reason] : nil;
				NSMutableOrderedSet *merged = [NSMutableOrderedSet orderedSetWithArray:ids];
				[merged addObjectsFromArray:more ?: @[]];
				NSUInteger added = merged.count - ids.count;
				NSMutableSet *extra = [NSMutableSet setWithArray:more ?: @[]];
				[extra minusSet:[NSSet setWithArray:ids]];
				if (newLatestId > 0 && ![ids containsObject:@(newLatestId)]) [extra addObject:@(newLatestId)];
				@synchronized (self) {
					if (!BSNewerOnlyVersions) BSNewerOnlyVersions = [NSMutableDictionary dictionary];
					BSNewerOnlyVersions[@(appId)] = extra;
				}
				[self log:@"%@: %lu yeni sürüm eklendi%@", name, (unsigned long)added, more ? @"" : [NSString stringWithFormat:@" (liste alınamadı: %@)", spoofProblem ?: reason ?: @"?"]];
				if (added > 0 && newLatestId > latestId) done(merged.array, newLatest, newLatestId, nil);
				else done(merged.array, latest, latestId, nil);
			}];
		}];
	});
}

#pragma mark - Tek sürümün bilgisi

// Apple'ın bir sürüm için verdiği indirme kaydı (songList[0]): URL, sinfs, metadata, md5.
// versionId 0 ise en güncel sürüm. completion ana thread'de.
+ (void)fetchItemForAppId:(long long)appId versionId:(long long)versionId completion:(void (^)(NSDictionary *, NSString *))completion
{
	void (^done)(NSDictionary *, NSString *) = ^(NSDictionary *item, NSString *problem) {
		dispatch_async(dispatch_get_main_queue(), ^{ completion(item, problem); });
	};
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		if (![self loadFrameworks]) { done(nil, BSL(@"Couldn't load StoreServices.")); return; }
		NSString *guid = [self cachedGUID];
		NSString *url = [NSString stringWithFormat:@"https://buy.itunes.apple.com/WebObjects/MZFinance.woa/wa/volumeStoreDownloadProduct?guid=%@", guid];
		NSData *body = [self bodyForAppId:appId versionId:versionId guid:guid];
		BOOL olderDevice = [[UIDevice currentDevice].systemVersion compare:kBSSpoofedOS options:NSNumericSearch] == NSOrderedAscending;
		// Önce normal istek; Apple sürümü vermezse ya da yerine bu cihazla uyumlu başka bir sürümü verirse
		// (yeni iOS isteyen sürümlerde olur) istek daha yeni bir iOS'un App Store'u gibi tekrarlanır.
		__block void (^attempt)(BOOL);
		__block __weak void (^weakAttempt)(BOOL);
		__block NSString *firstProblem = nil;
		attempt = ^(BOOL spoof) {
			NSString *name = spoof ? [NSString stringWithFormat:@"sürüm %lld (iOS %@ gibi)", versionId, kBSSpoofedOS] : [NSString stringWithFormat:@"sürüm %lld", versionId];
			[self sendAttempt:name configure:^(SSMutableURLRequestProperties *p) {
				[p setURL:[NSURL URLWithString:url]];
			} headers:spoof ? [self newerOSHeaders] : nil body:body completion:^(NSDictionary *plist, NSString *problem) {
				NSArray *songs = [plist[@"songList"] isKindOfClass:[NSArray class]] ? plist[@"songList"] : nil;
				NSDictionary *item = [songs.firstObject isKindOfClass:[NSDictionary class]] ? songs.firstObject : nil;
				NSDictionary *meta = [item[@"metadata"] isKindOfClass:[NSDictionary class]] ? item[@"metadata"] : nil;
				id returned = meta[@"softwareVersionExternalIdentifier"];
				BOOL mismatch = item && versionId > 0 && [returned respondsToSelector:@selector(longLongValue)] && [returned longLongValue] != versionId;
				if (mismatch) [self log:@"%@: Apple farklı bir sürüm kaydı döndürdü (%@)", name, returned];
				if ((!item || mismatch) && !spoof && olderDevice && versionId > 0) {
					void (^again)(BOOL) = weakAttempt;
					if (!item) {
						NSString *reason = problem;
						if (plist) [self versionIdsFromPlist:plist name:name latest:NULL latestId:NULL problem:&reason];
						firstProblem = reason;
					}
					if (again) { again(YES); return; }
				}
				// Taklitli istek de olmadıysa: bu sürüm sadece yeni iOS'lu cihazlara veriliyor demektir.
				if (spoof && (!item || mismatch) && [self isNewerOSOnlyVersion:versionId appId:appId]) {
					[self log:@"%@: ayrıntı alınamadı (ilk deneme: %@)", name, firstProblem ?: @"başka sürüm döndü"];
					done(nil, BSL(@"Apple gives this version's details only to devices with a newer iOS. You can still download it by its ID."));
					attempt = nil;
					return;
				}
				if (item) {
					if (![item[@"URL"] isKindOfClass:[NSString class]])
						[self log:@"%@: kayıtta indirme adresi yok (anahtarlar: %@)", name, [[item.allKeys sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@","]];
					done(item, nil);
					attempt = nil;
					return;
				}
				NSString *reason = problem;
				if (plist) [self versionIdsFromPlist:plist name:name latest:NULL latestId:NULL problem:&reason];
				done(nil, reason ?: BSL(@"The App Store didn't return this version."));
				attempt = nil;
			}];
		};
		weakAttempt = attempt;
		attempt(NO);
	});
}

static NSDate *BSHTTPDate(NSString *text)
{
	if (![text isKindOfClass:[NSString class]]) return nil;
	static NSDateFormatter *formatter;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		formatter = [NSDateFormatter new];
		formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
		formatter.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
		formatter.dateFormat = @"EEE, dd MMM yyyy HH:mm:ss zzz";
	});
	@synchronized (formatter) { return [formatter dateFromString:text]; }
}

#pragma mark - Uzaktaki IPA'nın Info.plist'i (ipatool get-version-metadata yöntemi)

// Eşzamanlı (arka plan thread'inde) Range isteği. total: dosyanın toplam boyutu (Content-Range'den).
static NSData *BSRangeGET(NSString *url, NSString *range, long long *total, NSInteger *status)
{
	NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
	[request setValue:[@"bytes=" stringByAppendingString:range] forHTTPHeaderField:@"Range"];
	request.timeoutInterval = 20;
	dispatch_semaphore_t done = dispatch_semaphore_create(0);
	__block NSData *result = nil;
	__block NSHTTPURLResponse *http = nil;
	__block NSError *failure = nil;
	NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
		result = data;
		failure = error;
		http = [response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)response : nil;
		dispatch_semaphore_signal(done);
	}];
	[task resume];
	if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(30 * NSEC_PER_SEC))) != 0) {
		// Zaman aşımı: isteği iptal et ve tamamlanmasını bekle (değişkenler ondan sonra okunur).
		[task cancel];
		dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)));
		if (status) *status = -1;   // -1: zaman aşımı
		return nil;
	}
	if (status) *status = failure ? -2 : http.statusCode;   // -2: bağlantı hatası
	if (http.statusCode != 206) return nil;   // sunucu Range'i desteklemiyorsa tüm dosyayı indirmeyelim
	if (total) {
		NSString *contentRange = nil;
		for (NSString *name in http.allHeaderFields)
			if ([name caseInsensitiveCompare:@"Content-Range"] == NSOrderedSame) contentRange = http.allHeaderFields[name];
		NSRange slash = [contentRange rangeOfString:@"/" options:NSBackwardsSearch];
		*total = slash.location != NSNotFound ? [[contentRange substringFromIndex:NSMaxRange(slash)] longLongValue] : 0;
	}
	return result;
}

// IPA'nın tamamını indirmeden ana uygulamanın Info.plist'ini okur:
// sonundaki zip dizini -> "Payload/X.app/Info.plist" kaydı -> sadece o kayıt indirilip açılır.
// Dönen: version, build, released (Info.plist'teki releaseDate ya da zip'teki dosya tarihi), size.
// Hata olursa nil; problem nedenini söyler.
static NSString *BSFileServerProblem(NSInteger status)
{
	if (status == -1) return BSL(@"Apple's file server didn't answer in time.");
	if (status == -2 || status == 0) return BSL(@"Couldn't connect to Apple's file server.");
	if (status == 403 || status == 404 || status == 410) return BSLF(@"This version's package is no longer on Apple's servers (HTTP %ld).", (long)status);
	if (status == 200) return BSL(@"Apple's file server doesn't allow reading part of the package.");
	return BSLF(@"Apple's file server returned an error (HTTP %ld).", (long)status);
}

// Ana uygulamanın çalıştırılabilir dosyasının zip içindeki adı:
// Info.plist ile aynı klasör + CFBundleExecutable (yoksa ".app" klasörünün adı).
static NSData *BSExecutableEntryName(NSData *cd, BSRZEntry plistEntry, NSDictionary *plist)
{
	if ((uint64_t)plistEntry.nameOffset + plistEntry.nameLength > cd.length || plistEntry.nameLength == 0) return nil;
	NSString *plistName = [[NSString alloc] initWithBytes:(const uint8_t *)cd.bytes + plistEntry.nameOffset length:plistEntry.nameLength encoding:NSUTF8StringEncoding];
	NSRange slash = [plistName rangeOfString:@"/" options:NSBackwardsSearch];
	if (!plistName || slash.location == NSNotFound) return nil;
	NSString *folder = [plistName substringToIndex:slash.location];   // ".../X.app"
	id executable = plist[@"CFBundleExecutable"];
	NSString *exe = [executable isKindOfClass:[NSString class]] && [executable length] ? executable : [[folder lastPathComponent] stringByDeletingPathExtension];
	if (!exe.length || [exe containsString:@"/"]) return nil;
	return [[NSString stringWithFormat:@"%@/%@", folder, exe] dataUsingEncoding:NSUTF8StringEncoding];
}

// Uygulamanın dilleri: ".app" klasörünün hemen altındaki "<dil>.lproj" klasörleri (zip dizininden, indirmeden).
static NSArray<NSString *> *BSBundleLanguages(NSData *cd, BSRZEntry plistEntry)
{
	if ((uint64_t)plistEntry.nameOffset + plistEntry.nameLength > cd.length) return nil;
	NSString *plistName = [[NSString alloc] initWithBytes:(const uint8_t *)cd.bytes + plistEntry.nameOffset length:plistEntry.nameLength encoding:NSUTF8StringEncoding];
	NSRange slash = [plistName rangeOfString:@"/" options:NSBackwardsSearch];
	if (!plistName || slash.location == NSNotFound) return nil;
	NSString *prefix = [[plistName substringToIndex:slash.location] stringByAppendingString:@"/"];
	NSMutableOrderedSet *found = [NSMutableOrderedSet orderedSet];
	const uint8_t *p = cd.bytes, *end = p + cd.length;
	while (p + 46 <= end && p[0] == 0x50 && p[1] == 0x4b && p[2] == 0x01 && p[3] == 0x02) {
		uint16_t nameLength = (uint16_t)(p[28] | (p[29] << 8)), extraLength = (uint16_t)(p[30] | (p[31] << 8)), commentLength = (uint16_t)(p[32] | (p[33] << 8));
		if (p + 46 + nameLength > end) break;
		NSString *name = [[NSString alloc] initWithBytes:p + 46 length:nameLength encoding:NSUTF8StringEncoding];
		if ([name hasPrefix:prefix]) {
			NSString *rest = [name substringFromIndex:prefix.length];
			NSRange cut = [rest rangeOfString:@".lproj/"];
			if (cut.location != NSNotFound && cut.location > 0 && [[rest substringToIndex:cut.location] rangeOfString:@"/"].location == NSNotFound) {
				NSString *code = [rest substringToIndex:cut.location];
				if (![code isEqualToString:@"Base"]) [found addObject:code];
			}
		}
		p += 46 + nameLength + extraLength + commentLength;
		if (found.count > 200) break;
	}
	return found.array;
}

// Uyumluluk için çalıştırılabilir dosyanın sadece başını okur (32/64-bit). Hata ölümcül değildir.
static const uint64_t kBSExecutablePrefix = 65536;

+ (NSDictionary *)readRemoteExecutableHeader:(NSString *)url cd:(NSData *)cd plistEntry:(BSRZEntry)plistEntry plist:(NSDictionary *)plist total:(long long)total versionId:(long long)versionId
{
	NSData *name = BSExecutableEntryName(cd, plistEntry, plist);
	BSRZEntry exe;
	if (!name || BSRZFindEntryNamed(cd.bytes, cd.length, name.bytes, name.length, &exe) != 0) {
		[self log:@"sürüm %lld: çalıştırılabilir dosya bulunamadı", versionId];
		return nil;
	}
	uint64_t want = MIN(exe.compressedSize, kBSExecutablePrefix);
	if (want == 0 || exe.localOffset >= (uint64_t)total) return nil;
	uint64_t last = MIN(exe.localOffset + 30 + 1024 + want, (uint64_t)total) - 1;
	NSInteger status = 0;
	NSData *chunk = BSRangeGET(url, [NSString stringWithFormat:@"%llu-%llu", exe.localOffset, last], NULL, &status);
	int64_t headerLength = chunk ? BSRZLocalHeaderLength(chunk.bytes, chunk.length) : -1;
	if (headerLength < 0 || (uint64_t)headerLength >= chunk.length) {
		[self log:@"sürüm %lld: çalıştırılabilir dosyanın başı okunamadı (HTTP %ld)", versionId, (long)status];
		return nil;
	}
	const uint8_t *raw = (const uint8_t *)chunk.bytes + headerLength;
	size_t rawLength = (size_t)MIN((uint64_t)(chunk.length - (NSUInteger)headerLength), want);
	NSDictionary *fields = nil;
	if (exe.method == 0) {
		fields = [BSCompat fieldsFromExecutablePrefix:raw length:rawLength];
	} else if (exe.method == 8) {
		uint8_t *out = NULL;
		int64_t n = BSZipInflatePrefix(raw, rawLength, 262144, &out);
		if (n > 0) fields = [BSCompat fieldsFromExecutablePrefix:out length:(size_t)n];
		free(out);
	}
	if (!fields.count) [self log:@"sürüm %lld: mimari anlaşılamadı", versionId];
	return fields;
}

// Uzaktaki IPA'nın zip dizinini ve ana uygulamanın Info.plist'ini okur.
// Dönen: cd (NSData), entry (NSValue: BSRZEntry), plist (NSDictionary), total (NSNumber). Hata: nil.
+ (NSDictionary *)readRemotePackage:(NSString *)url versionId:(long long)versionId problem:(NSString **)problem
{
	long long total = 0;
	NSInteger status = 0;
	NSString *unreadable = BSL(@"This version's package couldn't be read.");
	NSData *tail = BSRangeGET(url, @"-262144", &total, &status);
	if ((!tail || total <= 0) && status != -1 && status != -2) {
		// Bazı (eski) paket sunucuları "son N bayt" biçimini desteklemiyor: önce boyutu öğren, sonra açık aralık iste.
		long long probeTotal = 0;
		NSInteger probeStatus = 0;
		if (BSRangeGET(url, @"0-0", &probeTotal, &probeStatus) && probeTotal > 0) {
			long long start = MAX(0LL, probeTotal - 262144);
			tail = BSRangeGET(url, [NSString stringWithFormat:@"%lld-%lld", start, probeTotal - 1], &total, &status);
			[self log:@"sürüm %lld: son kısım açık aralıkla istendi (HTTP %ld)", versionId, (long)status];
		}
	}
	if (!tail || total <= 0) {
		[self log:@"sürüm %lld: IPA sonu okunamadı (HTTP %ld)", versionId, (long)status];
		if (problem) *problem = BSFileServerProblem(status);
		return nil;
	}
	uint64_t cdOffset = 0, cdSize = 0;
	int r = BSRZParseTail(tail.bytes, tail.length, (uint64_t)total, &cdOffset, &cdSize);
	if (r == -2) {
		long long start = MAX(0LL, total - 4194304);
		tail = BSRangeGET(url, [NSString stringWithFormat:@"%lld-%lld", start, total - 1], NULL, &status);
		r = tail ? BSRZParseTail(tail.bytes, tail.length, (uint64_t)total, &cdOffset, &cdSize) : -1;
	}
	if (r != 0) { [self log:@"sürüm %lld: zip dizini bulunamadı (%d)", versionId, r]; if (problem) *problem = unreadable; return nil; }

	uint64_t tailStart = (uint64_t)total - tail.length;
	NSData *cd;
	if (cdOffset >= tailStart) {
		cd = [tail subdataWithRange:NSMakeRange((NSUInteger)(cdOffset - tailStart), (NSUInteger)cdSize)];
	} else {
		if (cdSize == 0 || cdSize > 64ull * 1024 * 1024) { if (problem) *problem = unreadable; return nil; }
		cd = BSRangeGET(url, [NSString stringWithFormat:@"%llu-%llu", cdOffset, cdOffset + cdSize - 1], NULL, &status);
		if (cd.length != cdSize) {
			[self log:@"sürüm %lld: zip dizini indirilemedi (HTTP %ld)", versionId, (long)status];
			if (problem) *problem = cd ? unreadable : BSFileServerProblem(status);
			return nil;
		}
	}

	BSRZEntry entry;
	if (BSRZFindMainInfoPlist(cd.bytes, cd.length, &entry) != 0 || entry.compressedSize > 16 * 1024 * 1024) {
		[self log:@"sürüm %lld: Info.plist bulunamadı", versionId];
		if (problem) *problem = unreadable;
		return nil;
	}
	// Yerel başlık + veri (yerel başlıktaki ad/ek alan uzunluğu bilinmediği için biraz pay bırakılır)
	uint64_t want = 30 + 1024 + entry.compressedSize;
	uint64_t last = MIN(entry.localOffset + want, (uint64_t)total) - 1;
	NSData *chunk = BSRangeGET(url, [NSString stringWithFormat:@"%llu-%llu", entry.localOffset, last], NULL, &status);
	int64_t headerLength = chunk ? BSRZLocalHeaderLength(chunk.bytes, chunk.length) : -1;
	if (headerLength > 0 && (uint64_t)headerLength + entry.compressedSize > chunk.length) {
		last = MIN(entry.localOffset + (uint64_t)headerLength + entry.compressedSize, (uint64_t)total) - 1;
		chunk = BSRangeGET(url, [NSString stringWithFormat:@"%llu-%llu", entry.localOffset, last], NULL, &status);
	}
	if (headerLength < 0 || !chunk || (uint64_t)headerLength + entry.compressedSize > chunk.length) {
		[self log:@"sürüm %lld: Info.plist indirilemedi (HTTP %ld)", versionId, (long)status];
		if (problem) *problem = chunk ? unreadable : BSFileServerProblem(status);
		return nil;
	}
	const uint8_t *raw = (const uint8_t *)chunk.bytes + headerLength;
	NSData *plistData = nil;
	if (entry.method == 0) {
		plistData = [NSData dataWithBytes:raw length:(NSUInteger)entry.compressedSize];
	} else if (entry.method == 8) {
		uint8_t *out = NULL;
		int64_t n = BSZipInflateBuffer(raw, (size_t)entry.compressedSize, entry.size, &out);
		if (n >= 0) plistData = [NSData dataWithBytesNoCopy:out length:(NSUInteger)n freeWhenDone:YES];
	}
	id plist = plistData ? [NSPropertyListSerialization propertyListWithData:plistData options:0 format:NULL error:nil] : nil;
	if (![plist isKindOfClass:[NSDictionary class]]) { [self log:@"sürüm %lld: Info.plist açılamadı", versionId]; if (problem) *problem = unreadable; return nil; }

	return @{@"cd": cd, @"entry": [NSValue valueWithBytes:&entry objCType:@encode(BSRZEntry)], @"plist": plist, @"total": @(total)};
}

// Sürüm bilgisi şeması: yeni alanlar eklenince artırılır; eski önbellek kayıtları
// isInfoComplete'te eksik sayılıp bir kez daha okunur.
static const NSInteger kBSInfoSchema = 2;

// IPA'nın Info.plist'inden gösterilebilecek ek ayrıntılar (hepsi isteğe bağlı; yoksa eklenmez).
static NSDictionary *BSAppDetailFields(NSDictionary *plist)
{
	NSMutableDictionary *d = [NSMutableDictionary dictionary];
	d[@"schema"] = @(kBSInfoSchema);
	NSString *(^str)(id) = ^NSString *(id v){ return ([v isKindOfClass:[NSString class]] && [v length]) ? v : nil; };
	NSArray *(^strings)(id) = ^NSArray *(id v){
		if (![v isKindOfClass:[NSArray class]]) return nil;
		NSMutableArray *o = [NSMutableArray array];
		for (id x in v) if ([x isKindOfClass:[NSString class]] && [x length] && ![o containsObject:x]) [o addObject:x];
		return o.count ? o : nil;
	};

	if (str(plist[@"CFBundleDisplayName"])) d[@"displayName"] = str(plist[@"CFBundleDisplayName"]);
	if (str(plist[@"CFBundleExecutable"])) d[@"executable"] = str(plist[@"CFBundleExecutable"]);
	if (str(plist[@"CFBundleIdentifier"])) d[@"bundleId"] = str(plist[@"CFBundleIdentifier"]);
	if (str(plist[@"CFBundleDevelopmentRegion"])) d[@"region"] = str(plist[@"CFBundleDevelopmentRegion"]);
	if (str(plist[@"DTPlatformVersion"])) d[@"platformVersion"] = str(plist[@"DTPlatformVersion"]);
	if (str(plist[@"DTPlatformBuild"])) d[@"platformBuild"] = str(plist[@"DTPlatformBuild"]);
	if (str(plist[@"DTCompiler"])) d[@"compiler"] = str(plist[@"DTCompiler"]);

	NSString *cat = str(plist[@"LSApplicationCategoryType"]);
	if (cat) d[@"category"] = [cat hasPrefix:@"public.app-category."] ? [cat substringFromIndex:19] : cat;

	// Yönelimler
	NSMutableArray *o = [NSMutableArray array];
	for (NSString *v in (strings(plist[@"UISupportedInterfaceOrientations"]) ?: @[])) {
		if ([v containsString:@"Portrait"] && ![o containsObject:@"portrait"]) [o addObject:@"portrait"];
		else if ([v containsString:@"Landscape"] && ![o containsObject:@"landscape"]) [o addObject:@"landscape"];
	}
	if (o.count) d[@"orientations"] = o;

	if (strings(plist[@"UIBackgroundModes"])) d[@"backgroundModes"] = strings(plist[@"UIBackgroundModes"]);
	if (strings(plist[@"LSApplicationQueriesSchemes"])) d[@"queriedSchemes"] = strings(plist[@"LSApplicationQueriesSchemes"]);
	if (strings(plist[@"UIAppFonts"])) d[@"fonts"] = strings(plist[@"UIAppFonts"]);

	// Gizlilik izinleri: NS...UsageDescription anahtarları
	NSMutableArray *privacy = [NSMutableArray array];
	for (NSString *key in plist) {
		if ([key hasPrefix:@"NS"] && [key hasSuffix:@"UsageDescription"] && key.length > 18) {
			NSString *name = [key substringWithRange:NSMakeRange(2, key.length - 18)];
			if (name.length && ![privacy containsObject:name]) [privacy addObject:name];
		}
	}
	if (privacy.count) { [privacy sortUsingSelector:@selector(localizedCaseInsensitiveCompare:)]; d[@"privacy"] = privacy; }

	// Kaydettiği URL şemaları
	NSMutableArray *schemes = [NSMutableArray array];
	for (NSDictionary *t in ([plist[@"CFBundleURLTypes"] isKindOfClass:[NSArray class]] ? plist[@"CFBundleURLTypes"] : @[])) {
		for (id v in ([t isKindOfClass:[NSDictionary class]] && [t[@"CFBundleURLSchemes"] isKindOfClass:[NSArray class]] ? t[@"CFBundleURLSchemes"] : @[]))
			if ([v isKindOfClass:[NSString class]] && [v length] && ![schemes containsObject:v]) [schemes addObject:v];
	}
	if (schemes.count) d[@"urlSchemes"] = schemes;

	id ats = plist[@"NSAppTransportSecurity"];
	if ([ats isKindOfClass:[NSDictionary class]] && [ats[@"NSAllowsArbitraryLoads"] boolValue]) d[@"atsArbitrary"] = @YES;
	if ([plist[@"UIFileSharingEnabled"] boolValue]) d[@"fileSharing"] = @YES;
	if (plist[@"ITSAppUsesNonExemptEncryption"] && [plist[@"ITSAppUsesNonExemptEncryption"] respondsToSelector:@selector(boolValue)])
		d[@"nonExemptEncryption"] = @([plist[@"ITSAppUsesNonExemptEncryption"] boolValue]);

	return d;
}

+ (NSDictionary *)readRemoteInfoPlist:(NSString *)url versionId:(long long)versionId problem:(NSString **)problem
{
	NSDictionary *package = [self readRemotePackage:url versionId:versionId problem:problem];
	if (!package) return nil;
	NSData *cd = package[@"cd"];
	NSDictionary *plist = package[@"plist"];
	long long total = [package[@"total"] longLongValue];
	BSRZEntry entry;
	[package[@"entry"] getValue:&entry];

	NSMutableDictionary *info = [NSMutableDictionary dictionary];
	// Eski uygulamaların çoğunda CFBundleShortVersionString yok: o zaman sürüm numarası CFBundleVersion'dır.
	id version = plist[@"CFBundleShortVersionString"] ?: plist[@"bundleShortVersionString"];
	if (![version description].length) version = plist[@"CFBundleVersion"];
	if ([version description].length) info[@"version"] = [[NSString stringWithFormat:@"%@", version] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
	if (plist[@"CFBundleVersion"]) info[@"build"] = [NSString stringWithFormat:@"%@", plist[@"CFBundleVersion"]];
	// Tarih: Info.plist'te releaseDate varsa o, yoksa zip içindeki Info.plist dosyasının tarihi (ipatool ile aynı)
	NSDate *released = nil;
	id rawDate = plist[@"releaseDate"] ?: plist[@"ReleaseDate"];
	if ([rawDate isKindOfClass:[NSDate class]]) released = rawDate;
	else if ([rawDate isKindOfClass:[NSString class]]) released = [[NSISO8601DateFormatter new] dateFromString:rawDate];
	else if ([rawDate isKindOfClass:[NSNumber class]]) released = [NSDate dateWithTimeIntervalSince1970:[rawDate doubleValue]];
	if (!released && entry.modified > 0) released = [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)entry.modified];
	if (released) info[@"released"] = released;
	info[@"size"] = @(total);
	info[@"dateSource"] = @"infoplist";
	// Uyumluluk: minimum iOS, cihaz ailesi ve 32/64-bit
	[info addEntriesFromDictionary:[BSCompat fieldsFromInfoPlist:plist]];
	[info addEntriesFromDictionary:BSAppDetailFields(plist)];
	NSDictionary *executable = [self readRemoteExecutableHeader:url cd:cd plistEntry:entry plist:plist total:total versionId:versionId];
	if (executable.count) [info addEntriesFromDictionary:executable];
	NSArray *languages = BSBundleLanguages(cd, entry);
	if (languages.count) info[@"languages"] = languages;
	// Kod imzası da build ve tarihle birlikte sorulur (sadece hızlı yollar; en fazla 8 MB).
	// Hızlı yol olmazsa sigTried işaretlenir: elle kontrol (dosyanın tamamı) yine yapılabilir.
	if ([self autoSignatureCheck]) {
		NSData *exeName = BSExecutableEntryName(cd, entry, plist);
		BSRZEntry exe;
		NSDictionary *signature = nil;
		uint64_t downloaded = 0;
		if (exeName && BSRZFindEntryNamed(cd.bytes, cd.length, exeName.bytes, exeName.length, &exe) == 0 && (exe.method == 0 || exe.method == 8))
			signature = [self fastSignatureForURL:url exe:exe total:(uint64_t)total versionId:versionId downloaded:&downloaded maxBytes:8ull * 1024 * 1024];
		if (signature) {
			[info addEntriesFromDictionary:signature];
			[self log:@"imza: sürüm %lld · CodeDirectory v=%x · DER %@ · %@ (otomatik, %llu bayt)", versionId, [signature[@"sigCDVersion"] unsignedIntValue],
			          [signature[@"sigDER"] boolValue] ? @"var" : @"yok", [signature[@"sigModern"] boolValue] ? @"iOS 15+ kurabilir" : @"ESKİ İMZA", downloaded];
		} else {
			info[@"sigTried"] = @YES;
		}
	}
	// Eski imza kuralını gerçek kurulumlarla karşılaştırabilmek için derleme bilgisi log'a yazılır.
	[self log:@"sürüm %lld: %@ · Xcode %@ (%@) · SDK %@ (%@) · tarih %@", versionId, info[@"version"] ?: @"?",
	          info[@"DTXcode"] ?: @"-", info[@"DTXcodeBuild"] ?: @"-", info[@"DTSDKName"] ?: @"-", info[@"DTSDKBuild"] ?: @"-", released ?: @"-"];
	return info;
}

#pragma mark - Sürüm bilgileri (numara, build, yükleme tarihi, boyut)

static NSString *const kBSVersionInfoKey = @"BSVersionInfo";   // { "appId": { "versionId": {version, build, uploaded, size} } }

+ (NSDictionary *)cachedInfoForAppId:(long long)appId versionId:(long long)versionId
{
	NSDictionary *all = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kBSVersionInfoKey];
	NSDictionary *app = all[[NSString stringWithFormat:@"%lld", appId]];
	id info = [app isKindOfClass:[NSDictionary class]] ? app[[NSString stringWithFormat:@"%lld", versionId]] : nil;
	return [info isKindOfClass:[NSDictionary class]] ? info : nil;
}

+ (void)storeInfo:(NSDictionary *)info appId:(long long)appId versionId:(long long)versionId
{
	NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
	NSMutableDictionary *all = [[defaults dictionaryForKey:kBSVersionInfoKey] mutableCopy] ?: [NSMutableDictionary dictionary];
	NSString *appKey = [NSString stringWithFormat:@"%lld", appId];
	NSMutableDictionary *app = [all[appKey] isKindOfClass:[NSDictionary class]] ? [all[appKey] mutableCopy] : [NSMutableDictionary dictionary];
	app[[NSString stringWithFormat:@"%lld", versionId]] = info;
	all[appKey] = app;
	[defaults setObject:all forKey:kBSVersionInfoKey];
}

// Bekleyen istekler: aynı anda en fazla 2 istek gider, aynı sürüm iki kez sorulmaz.
static NSMutableArray<NSDictionary *> *BSInfoQueue;
static NSMutableDictionary<NSString *, NSMutableArray *> *BSInfoWaiters;
static NSMutableSet<NSString *> *BSInfoFailed;                       // bu oturumda bir daha sorulmayacaklar
static NSMutableDictionary<NSString *, NSString *> *BSInfoProblems;  // bulunamayanların nedeni
static NSInteger BSInfoInFlight;
static const NSInteger kBSMaxInfoRequests = 2;

+ (void)prepareInfoQueue
{
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		BSInfoQueue = [NSMutableArray array];
		BSInfoWaiters = [NSMutableDictionary dictionary];
		BSInfoFailed = [NSMutableSet set];
		BSInfoProblems = [NSMutableDictionary dictionary];
	});
}

+ (void)resolveVersionInfo:(long long)versionId appId:(long long)appId completion:(void (^)(NSDictionary *, NSString *))completion
{
	if (appId <= 0 || versionId <= 0) { completion(nil, BSL(@"Invalid version ID.")); return; }
	[self prepareInfoQueue];
	NSString *key = [NSString stringWithFormat:@"%lld:%lld", appId, versionId];
	NSDictionary *cached = [self cachedInfoForAppId:appId versionId:versionId];
	// Info.plist'ten okunmamış (eski) ya da tarihi eksik kayıtlar bu oturumda bir kez daha sorulur.
	// 1.5: uyumluluk bilgisi olmayan eski kayıtlar da bir kez daha sorulur.
	if (cached && ([self isInfoComplete:cached] || [BSInfoFailed containsObject:key])) { completion(cached, nil); return; }
	if (!cached && [BSInfoFailed containsObject:key]) { completion(nil, BSInfoProblems[key] ?: BSL(@"iTunes didn't return information for this version.")); return; }
	NSMutableArray *waiters = BSInfoWaiters[key];
	if (waiters) { [waiters addObject:[completion copy]]; return; }
	BSInfoWaiters[key] = [NSMutableArray arrayWithObject:[completion copy]];
	// En son istenen önce: kullanıcının şu an baktığı satırlar öne geçer.
	[BSInfoQueue insertObject:@{@"key": key, @"appId": @(appId), @"versionId": @(versionId)} atIndex:0];
	[self pumpInfoQueue];
}

+ (void)forgetFailuresForAppId:(long long)appId
{
	[self prepareInfoQueue];
	NSString *prefix = [NSString stringWithFormat:@"%lld:", appId];
	for (NSString *key in BSInfoFailed.allObjects) if ([key hasPrefix:prefix]) [BSInfoFailed removeObject:key];
	for (NSString *key in BSInfoProblems.allKeys) if ([key hasPrefix:prefix]) [BSInfoProblems removeObjectForKey:key];
}

+ (void)cancelPendingVersionInfo
{
	for (NSDictionary *job in BSInfoQueue) {
		for (void (^cb)(NSDictionary *, NSString *) in BSInfoWaiters[job[@"key"]]) cb(nil, nil);
		[BSInfoWaiters removeObjectForKey:job[@"key"]];
	}
	[BSInfoQueue removeAllObjects];
}

// Geçici sorunlar (bağlantı, zaman aşımı): bu oturumda tekrar denenebilir.
static BOOL BSIsTemporaryProblem(NSString *problem)
{
	return [problem isEqualToString:BSL(@"Apple's file server didn't answer in time.")] ||
	       [problem isEqualToString:BSL(@"Couldn't connect to Apple's file server.")] ||
	       [problem isEqualToString:BSL(@"The App Store service didn't answer in time.")];
}

+ (void)pumpInfoQueue
{
	while (BSInfoInFlight < kBSMaxInfoRequests && BSInfoQueue.count) {
		NSDictionary *job = BSInfoQueue.firstObject;
		[BSInfoQueue removeObjectAtIndex:0];
		BSInfoInFlight++;
		long long appId = [job[@"appId"] longLongValue], versionId = [job[@"versionId"] longLongValue];
		NSString *key = job[@"key"];
		[self fetchItemForAppId:appId versionId:versionId completion:^(NSDictionary *item, NSString *problem) {
			NSDictionary *meta = [item[@"metadata"] isKindOfClass:[NSDictionary class]] ? item[@"metadata"] : nil;
			NSMutableDictionary *info = [NSMutableDictionary dictionary];
			if ([meta[@"bundleShortVersionString"] isKindOfClass:[NSString class]] && [meta[@"bundleShortVersionString"] length]) info[@"version"] = meta[@"bundleShortVersionString"];
			if ([meta[@"bundleVersion"] isKindOfClass:[NSString class]]) info[@"build"] = meta[@"bundleVersion"];
			// Eski sürümlerde kısa sürüm numarası olmayabilir: build numarası sürüm numarası yerine geçer.
			if (!info[@"version"] && [info[@"build"] length]) info[@"version"] = info[@"build"];
			// Metadata'daki sürüm/build sadece yedek: asıl değerler IPA'nın Info.plist'inden gelir.
			NSString *url = [item[@"URL"] isKindOfClass:[NSString class]] ? item[@"URL"] : nil;
			if (!item) {
				[self finishInfo:nil problem:problem ?: BSL(@"iTunes didn't return information for this version.") key:key appId:appId versionId:versionId];
				return;
			}
			if (!url) {
				// Apple kaydı verdi ama indirme adresi yok: genelde 32-bit ya da sunucudan kaldırılmış sürümler.
				[self finishInfo:info.count ? info : nil
				         problem:BSL(@"Apple no longer serves this version (it may be a 32-bit version or removed from Apple's servers).")
				             key:key appId:appId versionId:versionId];
				return;
			}

			// Asıl kaynak IPA'nın kendi Info.plist'i (ipatool gibi): metadata bayat olabiliyor.
			// Okunamazsa yedek olarak paketin Last-Modified tarihi kullanılır.
			dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
				NSString *remoteProblem = nil;
				NSDictionary *remote = [self readRemoteInfoPlist:url versionId:versionId problem:&remoteProblem];
				NSDate *uploaded = nil;
				long long size = 0;
				if (!remote[@"released"]) {
					NSInteger status = 0;
					NSMutableURLRequest *probe = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:url]];
					[probe setValue:@"bytes=0-0" forHTTPHeaderField:@"Range"];
					probe.timeoutInterval = 15;
					dispatch_semaphore_t done = dispatch_semaphore_create(0);
					__block NSHTTPURLResponse *http = nil;
					NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:probe completionHandler:^(NSData *d, NSURLResponse *response, NSError *e) {
						http = [response isKindOfClass:[NSHTTPURLResponse class]] ? (NSHTTPURLResponse *)response : nil;
						dispatch_semaphore_signal(done);
					}];
					[task resume];
					if (dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(20 * NSEC_PER_SEC))) != 0) {
						[task cancel];
						dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)));
					}
					status = http.statusCode;
					for (NSString *name in http.allHeaderFields) {
						if ([name caseInsensitiveCompare:@"Last-Modified"] == NSOrderedSame) uploaded = BSHTTPDate(http.allHeaderFields[name]);
						if ([name caseInsensitiveCompare:@"Content-Range"] == NSOrderedSame) {
							NSString *range = http.allHeaderFields[name];
							NSRange slash = [range rangeOfString:@"/" options:NSBackwardsSearch];
							if (slash.location != NSNotFound) size = [[range substringFromIndex:NSMaxRange(slash)] longLongValue];
						}
					}
					if (!uploaded) [self log:@"sürüm %lld: tarih yok (HTTP %ld)", versionId, (long)status];
				}
				dispatch_async(dispatch_get_main_queue(), ^{
					if (remote) [info addEntriesFromDictionary:remote];   // Info.plist metadata'dan önceliklidir
					if (uploaded) info[@"uploaded"] = uploaded;
					if (size > 0 && !info[@"size"]) info[@"size"] = @(size);
					[self finishInfo:info problem:remoteProblem key:key appId:appId versionId:versionId];
				});
			});
		}];
	}
}

+ (void)finishInfo:(NSDictionary *)info problem:(NSString *)problem key:(NSString *)key appId:(long long)appId versionId:(long long)versionId
{
	dispatch_async(dispatch_get_main_queue(), ^{
		BSInfoInFlight = MAX(0, BSInfoInFlight - 1);
		// Önceden bilinen alanlar korunur, yeni gelenler üzerine yazılır.
		NSMutableDictionary *merged = [[self cachedInfoForAppId:appId versionId:versionId] mutableCopy] ?: [NSMutableDictionary dictionary];
		if (info) [merged addEntriesFromDictionary:info];
		BOOL useful = merged[@"version"] != nil;
		if (useful) [self storeInfo:merged appId:appId versionId:versionId];
		NSString *reason = useful ? nil : (problem ?: BSL(@"iTunes didn't return information for this version."));
		if (reason) {
			BSInfoProblems[key] = reason;
			[self log:@"sürüm %lld: bilinmiyor: %@", versionId, reason];
		}
		// Bilgi ya da tarih alınamadıysa bu oturumda tekrar sorulmaz; geçici sorunlar hariç.
		BOOL temporary = !useful && BSIsTemporaryProblem(reason);
		if (!temporary && (!useful || !(merged[@"released"] || merged[@"uploaded"]))) [BSInfoFailed addObject:key];
		NSDictionary *result = useful ? merged : nil;
		NSArray *callbacks = BSInfoWaiters[key];
		[BSInfoWaiters removeObjectForKey:key];
		for (void (^cb)(NSDictionary *, NSString *) in callbacks) cb(result, reason);
		[self pumpInfoQueue];
	});
}

#pragma mark - İndirilmiş IPA'dan sürüm bilgisi

+ (void)learnInfoFromIPA:(NSString *)path appId:(long long)appId versionId:(long long)versionId
{
	if (appId <= 0 || versionId <= 0 || path.length == 0) return;
	NSFileHandle *file = [NSFileHandle fileHandleForReadingAtPath:path];
	if (!file) return;
	unsigned long long total = [file seekToEndOfFile];
	unsigned long long tailLength = MIN(total, 4ull * 1024 * 1024);
	[file seekToFileOffset:total - tailLength];
	NSData *tail = [file readDataOfLength:(NSUInteger)tailLength];
	uint64_t cdOffset = 0, cdSize = 0;
	BSRZEntry entry;
	NSData *cd = nil;
	if (BSRZParseTail(tail.bytes, tail.length, total, &cdOffset, &cdSize) == 0 && cdSize < 64ull * 1024 * 1024) {
		[file seekToFileOffset:cdOffset];
		cd = [file readDataOfLength:(NSUInteger)cdSize];
	}
	if (cd.length != cdSize || BSRZFindMainInfoPlist(cd.bytes, cd.length, &entry) != 0 || entry.compressedSize > 16 * 1024 * 1024) {
		[file closeFile];
		[self log:@"sürüm %lld: indirilen IPA'da Info.plist bulunamadı", versionId];
		return;
	}
	[file seekToFileOffset:entry.localOffset];
	NSData *header = [file readDataOfLength:30 + 1024];
	int64_t headerLength = BSRZLocalHeaderLength(header.bytes, header.length);
	NSData *raw = nil;
	if (headerLength > 0) {
		[file seekToFileOffset:entry.localOffset + (uint64_t)headerLength];
		raw = [file readDataOfLength:(NSUInteger)entry.compressedSize];
	}
	[file closeFile];
	NSData *plistData = nil;
	if (raw.length == entry.compressedSize) {
		if (entry.method == 0) plistData = raw;
		else if (entry.method == 8) {
			uint8_t *out = NULL;
			int64_t n = BSZipInflateBuffer(raw.bytes, raw.length, entry.size, &out);
			if (n >= 0) plistData = [NSData dataWithBytesNoCopy:out length:(NSUInteger)n freeWhenDone:YES];
		}
	}
	id plist = plistData ? [NSPropertyListSerialization propertyListWithData:plistData options:0 format:NULL error:nil] : nil;
	if (![plist isKindOfClass:[NSDictionary class]]) { [self log:@"sürüm %lld: indirilen IPA'nın Info.plist'i açılamadı", versionId]; return; }

	NSMutableDictionary *info = [NSMutableDictionary dictionary];
	id version = plist[@"CFBundleShortVersionString"];
	if (![version description].length) version = plist[@"CFBundleVersion"];
	if ([version description].length) info[@"version"] = [[version description] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
	if (plist[@"CFBundleVersion"]) info[@"build"] = [plist[@"CFBundleVersion"] description];
	if (entry.modified > 0) info[@"released"] = [NSDate dateWithTimeIntervalSince1970:(NSTimeInterval)entry.modified];
	info[@"dateSource"] = @"infoplist";
	if (!info[@"version"]) return;
	[info addEntriesFromDictionary:[BSCompat fieldsFromInfoPlist:plist]];
	[info addEntriesFromDictionary:BSAppDetailFields(plist)];
	NSData *exeName = BSExecutableEntryName(cd, entry, plist);
	BSZipArchive *zip = exeName ? BSZipOpen(path.fileSystemRepresentation) : NULL;
	if (zip) {
		NSString *exeString = [[NSString alloc] initWithData:exeName encoding:NSUTF8StringEncoding];
		const BSZipEntry *exe = exeString ? BSZipFind(zip, exeString.UTF8String) : NULL;
		uint8_t *prefix = NULL;
		int64_t n = exe ? BSZipRead(zip, exe, kBSExecutablePrefix * 4, &prefix) : -1;
		if (n > 0) [info addEntriesFromDictionary:[BSCompat fieldsFromExecutablePrefix:prefix length:(size_t)n]];
		free(prefix);
		// Kod imzası: IPA zaten cihazda, dosyayı açarken imza okunur (iOS 15+ kurulabilirlik).
		BSCSScanner *scanner = exe ? BSCSScannerCreate() : NULL;
		if (scanner) {
			BSZipStream(zip, exe, BSScannerSink, scanner);
			NSDictionary *signature = BSSignatureFields(scanner);
			BSCSScannerFree(scanner);
			if (signature) {
				[info addEntriesFromDictionary:signature];
				[self log:@"imza: sürüm %lld (indirilen IPA) · CodeDirectory v=%x · DER %@ · %@", versionId, [signature[@"sigCDVersion"] unsignedIntValue],
				          [signature[@"sigDER"] boolValue] ? @"var" : @"yok", [signature[@"sigModern"] boolValue] ? @"iOS 15+ kurabilir" : @"ESKİ İMZA"];
			}
		}
		BSZipClose(zip);
	}
	dispatch_async(dispatch_get_main_queue(), ^{
		NSMutableDictionary *merged = [[self cachedInfoForAppId:appId versionId:versionId] mutableCopy] ?: [NSMutableDictionary dictionary];
		[merged addEntriesFromDictionary:info];
		[self storeInfo:merged appId:appId versionId:versionId];
		[self prepareInfoQueue];
		NSString *key = [NSString stringWithFormat:@"%lld:%lld", appId, versionId];
		[BSInfoProblems removeObjectForKey:key];
		[self log:@"sürüm %lld: bilgi indirilen IPA'dan öğrenildi (%@)", versionId, info[@"version"]];
	});
}


#pragma mark - Kod imzası (iOS 15+ kurulabilirlik)

// Hızlı yollar: dosyanın tamamını indirmeden imzayı okur. Olmazsa nil (çağıran tüm dosyayı akışla okur).
//  - Sıkıştırılmamış (stored) dosya: imzanın yeri başlıktan hesaplanır, sadece o kısım istenir.
//  - Sıkıştırılmış (deflate) dosya: iOS'un kullanacağı dilim dosyanın sonundaysa sadece son kısım indirilir
//    ve ortasından açılır (BSZipInflateTail). Belirsiz çıkarsa daha uzun bir son kısımla tekrar denenir.
+ (NSDictionary *)fastSignatureForURL:(NSString *)url exe:(BSRZEntry)exe total:(uint64_t)total versionId:(long long)versionId downloaded:(uint64_t *)downloaded maxBytes:(uint64_t)maxBytes
{
	*downloaded = 0;
	NSInteger status = 0;
	uint64_t headLast = MIN(exe.localOffset + 30 + 2048 + 65536, total) - 1;
	NSData *head = BSRangeGET(url, [NSString stringWithFormat:@"%llu-%llu", exe.localOffset, headLast], NULL, &status);
	int64_t hl = head ? BSRZLocalHeaderLength(head.bytes, head.length) : -1;
	if (hl < 0 || (uint64_t)hl >= head.length) { [self log:@"imza: başlık okunamadı (HTTP %ld)", (long)status]; return nil; }
	*downloaded += head.length;
	uint64_t dataStart = exe.localOffset + (uint64_t)hl;
	const uint8_t *raw = (const uint8_t *)head.bytes + hl;
	size_t rawLength = head.length - (size_t)hl;

	NSData *prefix = nil;
	if (exe.method == 0) {
		prefix = [NSData dataWithBytes:raw length:rawLength];
	} else {
		uint8_t *out = NULL;
		int64_t n = BSZipInflatePrefix(raw, rawLength, 262144, &out);
		if (n > 0) prefix = [NSData dataWithBytesNoCopy:out length:(NSUInteger)n freeWhenDone:YES];
	}
	BSCSSliceInfo slices[8];
	int count = prefix ? BSCodeSignParseHead(prefix.bytes, prefix.length, slices, 8) : -1;
	int preferred = count > 0 ? BSCodeSignPreferredSlice(slices, count) : -1;
	if (preferred < 0) { [self log:@"imza: Mach-O başlığı anlaşılamadı"]; return nil; }
	BSCSSliceInfo slice = slices[preferred];
	BSCodeSignInfo info;

	if (exe.method == 0) {
		// Sıkıştırılmamış: dilim başlığı -> LC_CODE_SIGNATURE -> sadece imza.
		NSData *sliceHeader = prefix;
		if (slice.offset > 0) {
			uint64_t from = dataStart + slice.offset;
			sliceHeader = BSRangeGET(url, [NSString stringWithFormat:@"%llu-%llu", from, MIN(from + 262144, total) - 1], NULL, &status);
			*downloaded += sliceHeader.length;
		}
		uint32_t dataoff = 0, datasize = 0;
		if (!sliceHeader || BSCodeSignFindSignature(sliceHeader.bytes, sliceHeader.length, &dataoff, &datasize) != 0 || datasize > 16u * 1024 * 1024) return nil;
		uint64_t from = dataStart + slice.offset + dataoff;
		NSData *blob = BSRangeGET(url, [NSString stringWithFormat:@"%llu-%llu", from, from + datasize - 1], NULL, &status);
		*downloaded += blob.length;
		memset(&info, 0, sizeof(info));
		if (!blob || BSCodeSignParseBlob(blob.bytes, blob.length, &info) != 0) return nil;
		info.cputype = slice.cputype;
		[self log:@"imza: sürüm %lld sıkıştırılmamış dosyadan doğrudan okundu", versionId];
	} else {
		// Sıkıştırılmış: kullanılacak dilim en sondaysa imza dosyanın sonundadır.
		for (int i = 0; i < count; i++) if (slices[i].offset > slice.offset) { [self log:@"imza: arm64 dilimi sonda değil, hızlı yol yok"]; return nil; }
		uint64_t estimate = 0;
		uint32_t dataoff = 0, datasize = 0;
		if (count == 1 && BSCodeSignFindSignature(prefix.bytes, prefix.length, &dataoff, &datasize) == 0) estimate = datasize;
		else estimate = (slice.size ? slice.size : exe.size) / 4096 * 56 + 98304;   // SHA-1 + SHA-256 sayfa özetleri + pay
		uint64_t tailLength = MIN((uint64_t)exe.compressedSize, estimate + 262144);
		int result = -1;
		for (int attempt = 0; attempt < 4 && result != 0; attempt++) {
			if (*downloaded + tailLength > maxBytes) { [self log:@"imza: hızlı yol sınırı aşılacaktı (%llu bayt), bırakıldı", tailLength]; break; }
			uint64_t from = dataStart + exe.compressedSize - tailLength;
			NSData *tail = BSRangeGET(url, [NSString stringWithFormat:@"%llu-%llu", from, dataStart + exe.compressedSize - 1], NULL, &status);
			if (tail.length != tailLength) { [self log:@"imza: son kısım indirilemedi (HTTP %ld)", (long)status]; return nil; }
			*downloaded += tail.length;
			uint64_t bit = 0;
			uint8_t *a = NULL, *b = NULL;
			int64_t la = BSZipInflateTail(tail.bytes, tail.length, MIN((size_t)tail.length, (size_t)262144), 0x00, 512u * 1024 * 1024, &bit, &a);
			int64_t lb = la > 0 ? BSZipInflateFromBit(tail.bytes, tail.length, bit, 0xff, 512u * 1024 * 1024, &b) : -1;
			result = (la > 0 && lb == la) ? BSCodeSignFromTail(a, b, (size_t)la, &info) : -1;
			free(a); free(b);
			[self log:@"imza: son %llu bayt denendi (sonuç %d)", tailLength, result];
			if (result != 0) {
				if (tailLength >= exe.compressedSize) break;
				tailLength = MIN((uint64_t)exe.compressedSize, tailLength * 2);
			}
		}
		if (result != 0) return nil;
		info.cputype = slice.cputype;
	}
	return @{ @"sigChecked": @YES,
	          @"sigModern": @(BSCodeSignIsModern(&info) == 1),
	          @"sigCDVersion": @(info.cdVersion),
	          @"sigEntitlements": @(info.hasEntitlements != 0),
	          @"sigDER": @(info.hasDEREntitlements != 0) };
}

+ (void)checkSignatureForAppId:(long long)appId versionId:(long long)versionId
                      progress:(void (^)(long long done, long long total))progress
                    completion:(void (^)(NSDictionary *fields, NSString *problem))completion
{
	if (BSCurrentSignatureFetch) { completion(nil, BSL(@"Another signature check is in progress.")); return; }
	BSSignatureFetch *fetch = [BSSignatureFetch new];
	BSCurrentSignatureFetch = fetch;
	[self log:@"imza: sürüm %lld kontrol ediliyor", versionId];
	void (^fail)(NSString *) = ^(NSString *problem) {
		dispatch_async(dispatch_get_main_queue(), ^{
			if (BSCurrentSignatureFetch == fetch) BSCurrentSignatureFetch = nil;
			[self log:@"imza: sürüm %lld kontrol edilemedi: %@", versionId, problem ?: @"iptal"];
			completion(nil, fetch.cancelled ? nil : problem);
		});
	};
	[self fetchItemForAppId:appId versionId:versionId completion:^(NSDictionary *item, NSString *problem) {
		NSString *url = [item[@"URL"] isKindOfClass:[NSString class]] ? item[@"URL"] : nil;
		if (!url) { fail(problem ?: BSL(@"Apple no longer serves this version (it may be a 32-bit version or removed from Apple's servers).")); return; }
		if (fetch.cancelled) { fail(nil); return; }
		dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
			NSString *packageProblem = nil;
			NSDictionary *package = [self readRemotePackage:url versionId:versionId problem:&packageProblem];
			if (!package) { fail(packageProblem); return; }
			BSRZEntry plistEntry, exe;
			[package[@"entry"] getValue:&plistEntry];
			NSData *cd = package[@"cd"];
			NSData *name = BSExecutableEntryName(cd, plistEntry, package[@"plist"]);
			if (!name || BSRZFindEntryNamed(cd.bytes, cd.length, name.bytes, name.length, &exe) != 0 || (exe.method != 0 && exe.method != 8)) {
				fail(BSL(@"This version's package couldn't be read.")); return;
			}
			if (fetch.cancelled) { fail(nil); return; }
			uint64_t total = [package[@"total"] unsignedLongLongValue];

			void (^deliver)(NSDictionary *, NSString *) = ^(NSDictionary *fields, NSString *how) {
				[self log:@"imza: sürüm %lld · CodeDirectory v=%x · yetkiler %@ · DER %@ · %@ (%@)", versionId,
				          [fields[@"sigCDVersion"] unsignedIntValue], [fields[@"sigEntitlements"] boolValue] ? @"var" : @"yok",
				          [fields[@"sigDER"] boolValue] ? @"var" : @"yok", [fields[@"sigModern"] boolValue] ? @"iOS 15+ kurabilir" : @"ESKİ İMZA (iOS 15+ kuramaz)", how];
				NSMutableDictionary *merged = [[self cachedInfoForAppId:appId versionId:versionId] mutableCopy] ?: [NSMutableDictionary dictionary];
				[merged addEntriesFromDictionary:fields];
				[self storeInfo:merged appId:appId versionId:versionId];
				completion(fields, nil);
			};

			// Önce hızlı yol (birkaç yüz KB ile birkaç MB arası); olmazsa dosyanın tamamı akışla okunur.
			uint64_t downloaded = 0;
			NSDictionary *quick = [self fastSignatureForURL:url exe:exe total:total versionId:versionId downloaded:&downloaded maxBytes:UINT64_MAX];
			if (fetch.cancelled) { fail(nil); return; }
			if (quick) {
				NSString *how = [NSString stringWithFormat:@"hızlı yol, %llu / %llu bayt indirildi", downloaded, exe.compressedSize];
				dispatch_async(dispatch_get_main_queue(), ^{
					if (BSCurrentSignatureFetch == fetch) BSCurrentSignatureFetch = nil;
					deliver(quick, how);
				});
				return;
			}
			[self log:@"imza: sürüm %lld hızlı yol olmadı, dosyanın tamamı okunacak", versionId];
			uint64_t end = MIN(exe.localOffset + 30 + 65535ull * 2 + exe.compressedSize, total) - 1;
			fetch.scanner = BSCSScannerCreate();
			fetch.inflater = exe.method == 8 ? BSZipInflaterCreate() : NULL;
			if (!fetch.scanner || (exe.method == 8 && !fetch.inflater)) { fail(BSL(@"The code signature couldn't be read.")); return; }
			fetch.remaining = exe.compressedSize;
			fetch.compressedSize = exe.compressedSize;
			fetch.progress = progress;
			fetch.completion = ^(NSDictionary *fields, NSString *fetchProblem) {
				if (!fields) {
					[self log:@"imza: sürüm %lld kontrol edilemedi: %@", versionId, fetchProblem ?: @"iptal"];
					completion(nil, fetchProblem);
					return;
				}
				deliver(fields, @"dosyanın tamamı okundu");
			};
			[self log:@"imza: sürüm %lld çalıştırılabilir dosya %llu bayt (sıkıştırılmış) indirilecek", versionId, exe.compressedSize];
			[fetch startURL:url from:exe.localOffset to:end];
		});
	}];
}

+ (void)cancelSignatureCheck
{
	BSSignatureFetch *fetch = BSCurrentSignatureFetch;
	if (!fetch) return;
	fetch.cancelled = YES;
	[fetch.session invalidateAndCancel];
}

+ (BOOL)isCheckingSignature
{
	return BSCurrentSignatureFetch != nil;
}


#pragma mark - Otomatik imza kontrolü

static NSString *const kBSAutoSignatureKey = @"BSAutoSignatureCheck";

+ (BOOL)autoSignatureCheck
{
	id value = [[NSUserDefaults standardUserDefaults] objectForKey:kBSAutoSignatureKey];
	return value ? [value boolValue] : YES;   // varsayılan: açık
}

+ (void)setAutoSignatureCheck:(BOOL)enabled
{
	[[NSUserDefaults standardUserDefaults] setBool:enabled forKey:kBSAutoSignatureKey];
}

+ (BOOL)isInfoComplete:(NSDictionary *)info
{
	if (![info[@"dateSource"] isEqual:@"infoplist"] || !info[@"released"] || !info[@"compatChecked"]) return NO;
	// Eski şemalı kayıtlar (yeni alanlar yok) bir kez daha okunur.
	if ([info[@"schema"] integerValue] < kBSInfoSchema) return NO;
	// Otomatik imza kontrolü açıksa imzası hiç denenmemiş kayıtlar bir kez daha sorulur.
	if ([self autoSignatureCheck] && ![info[@"sigChecked"] boolValue] && ![info[@"sigTried"] boolValue]) return NO;
	return YES;
}

@end
