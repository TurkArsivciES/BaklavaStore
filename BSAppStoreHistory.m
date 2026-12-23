#import "BSAppStoreHistory.h"
#import "BSStore.h"
#import "BSLocalization.h"
#import "BSiTunesVersions.h"
#import "BSIPALibrary.h"

@implementation BSAppStoreHistory

static NSMutableDictionary<NSString *, NSArray *> *BSHistoryCache;

static NSString *BSCacheKey(long long appId) { return [NSString stringWithFormat:@"%@:%lld", [BSStore storeCountry], appId]; }

+ (NSArray<NSDictionary *> *)cachedHistoryForAppId:(long long)appId
{
	@synchronized (self) { return BSHistoryCache[BSCacheKey(appId)]; }
}

+ (BOOL)version:(NSString *)a matches:(NSString *)b
{
	if (!a.length || !b.length) return NO;
	if ([a isEqualToString:b]) return YES;
	NSArray *pa = [a componentsSeparatedByString:@"."], *pb = [b componentsSeparatedByString:@"."];
	NSUInteger n = MAX(pa.count, pb.count);
	for (NSUInteger i = 0; i < n; i++) {
		NSString *x = i < pa.count ? pa[i] : @"0", *y = i < pb.count ? pb[i] : @"0";
		// Sayı olmayan parçalar aynen eşleşmeli
		BOOL numeric = [x rangeOfCharacterFromSet:[[NSCharacterSet decimalDigitCharacterSet] invertedSet]].location == NSNotFound &&
		               [y rangeOfCharacterFromSet:[[NSCharacterSet decimalDigitCharacterSet] invertedSet]].location == NSNotFound;
		if (numeric ? x.longLongValue != y.longLongValue : ![x isEqualToString:y]) return NO;
	}
	return YES;
}

#pragma mark - Ayrıştırma

// "9.2.8", "Version 9.2.8", "Sürüm 9.2.8", "1.0 (123)"
static NSString *BSVersionFrom(NSString *text)
{
	if (![text isKindOfClass:[NSString class]] || text.length == 0 || text.length > 40) return nil;
	static NSRegularExpression *re;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ re = [NSRegularExpression regularExpressionWithPattern:@"^(?:[A-Za-zÇĞİÖŞÜçğıöşü]+\\s+)?v?([0-9]+(?:\\.[0-9A-Za-z]+){0,4})(?:\\s*\\([0-9]+\\))?$" options:0 error:nil]; });
	NSString *trimmed = [text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	NSTextCheckingResult *m = [re firstMatchInString:trimmed options:0 range:NSMakeRange(0, trimmed.length)];
	if (!m) return nil;
	NSString *v = [trimmed substringWithRange:[m rangeAtIndex:1]];
	// Yıl gibi tek sayılar ("2024") sürüm sayılmaz
	if ([v rangeOfString:@"."].location == NSNotFound) return nil;
	return v;
}

// ISO tarih, epoch, "Dec 3, 2024", "Dec 3", "3 Ara 2024", "2d ago", "2 gün önce", "Today", "Yesterday"
static NSDate *BSParseDateRaw(NSString *text);
static NSDate *BSParseDate(id value)
{
	if ([value isKindOfClass:[NSNumber class]]) {
		double t = [value doubleValue];
		if (t > 1e11) t /= 1000.0;
		return t > 946684800 && t < 4102444800 ? [NSDate dateWithTimeIntervalSince1970:t] : nil;   // 2000–2100
	}
	if (![value isKindOfClass:[NSString class]]) return nil;
	NSString *text = [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	if (text.length < 3 || text.length > 40) return nil;
	// "26.5.1" gibi sürüm numaraları tarih değildir (Apple'ın ISO okuyucusu bunu 1 Mayıs 0026 sanıyor).
	static NSRegularExpression *versionLike;
	static dispatch_once_t vonce;
	dispatch_once(&vonce, ^{ versionLike = [NSRegularExpression regularExpressionWithPattern:@"^v?[0-9]+(\\.[0-9A-Za-z]+)+$" options:0 error:nil]; });
	if ([versionLike firstMatchInString:text options:0 range:NSMakeRange(0, text.length)]) return nil;
	NSDate *parsed = BSParseDateRaw(text);
	// 2007 öncesi (App Store yok) ve yarından sonraki tarihler yok sayılır
	if (parsed && ([parsed timeIntervalSince1970] < 1167609600 || [parsed timeIntervalSinceNow] > 2 * 86400)) return nil;
	return parsed;
}

static NSDate *BSParseDateRaw(NSString *text)
{
	// ISO yalnızca gerçek ISO biçiminde denenir: 2024-12-03 ya da 2024-12-03T10:00:00Z
	BOOL isoLike = text.length >= 10 && [text characterAtIndex:4] == '-' && [text characterAtIndex:7] == '-';
	if (isoLike) {
	NSISO8601DateFormatter *iso = [NSISO8601DateFormatter new];
	NSDate *date = [iso dateFromString:text];
	if (date) return date;
	iso.formatOptions = NSISO8601DateFormatWithInternetDateTime | NSISO8601DateFormatWithFractionalSeconds;
	if ((date = [iso dateFromString:text])) return date;
	iso.formatOptions = NSISO8601DateFormatWithFullDate;
	if ((date = [iso dateFromString:text])) return date;
	if (text.length >= 10 && (date = [iso dateFromString:[text substringToIndex:10]])) return date;
	}
	NSDate *date = nil;

	// Göreli tarihler
	NSString *lower = text.lowercaseString;
	if ([lower isEqualToString:@"today"] || [lower isEqualToString:@"bugün"]) return [NSDate date];
	if ([lower isEqualToString:@"yesterday"] || [lower isEqualToString:@"dün"]) return [NSDate dateWithTimeIntervalSinceNow:-86400];
	static NSRegularExpression *relative;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ relative = [NSRegularExpression regularExpressionWithPattern:@"^([0-9]+)\\s*(s|sn|m|dk|min|mins|minutes?|h|hr|hrs|hours?|sa|saat|d|days?|g|gün|w|wk|weeks?|hf|hafta|mo|months?|ay|y|yr|years?|yıl)\\s*(ago|önce)?$" options:0 error:nil]; });
	NSTextCheckingResult *m = [relative firstMatchInString:lower options:0 range:NSMakeRange(0, lower.length)];
	if (m) {
		double n = [[lower substringWithRange:[m rangeAtIndex:1]] doubleValue];
		NSString *unit = [lower substringWithRange:[m rangeAtIndex:2]];
		double seconds = 86400;
		if ([unit isEqualToString:@"sa"] || [unit isEqualToString:@"saat"]) seconds = 3600;
		else if ([unit hasPrefix:@"s"]) seconds = 1;
		else if ([unit isEqualToString:@"m"] || [unit hasPrefix:@"min"] || [unit isEqualToString:@"dk"]) seconds = 60;
		else if ([unit hasPrefix:@"h"] && ![unit isEqualToString:@"hf"] && ![unit hasPrefix:@"haf"]) seconds = 3600;
		else if ([unit isEqualToString:@"sa"] || [unit isEqualToString:@"saat"]) seconds = 3600;
		else if ([unit hasPrefix:@"w"] || [unit isEqualToString:@"hf"] || [unit isEqualToString:@"hafta"]) seconds = 7 * 86400;
		else if ([unit hasPrefix:@"mo"] || [unit isEqualToString:@"ay"]) seconds = 30 * 86400;
		else if ([unit hasPrefix:@"y"]) seconds = 365 * 86400;
		return [NSDate dateWithTimeIntervalSinceNow:-n * seconds];
	}

	// Takvim tarihleri (İngilizce ve Türkçe; yıl yoksa bu yıl, gelecekte kalıyorsa geçen yıl)
	NSDateFormatter *f = [NSDateFormatter new];
	f.timeZone = [NSTimeZone timeZoneForSecondsFromGMT:0];
	NSString *cleaned = [text stringByReplacingOccurrencesOfString:@"." withString:@""];
	for (NSString *locale in @[@"en_US_POSIX", @"tr_TR"]) {
		f.locale = [NSLocale localeWithLocaleIdentifier:locale];
		for (NSString *format in @[@"MMM d, yyyy", @"MMMM d, yyyy", @"d MMM yyyy", @"d MMMM yyyy", @"yyyy-MM-dd", @"MMM d yyyy", @"dd/MM/yyyy", @"MM/dd/yyyy"]) {
			f.dateFormat = format;
			if ((date = [f dateFromString:cleaned])) return date;
		}
		for (NSString *format in @[@"MMM d", @"MMMM d", @"d MMM", @"d MMMM"]) {
			f.dateFormat = format;
			date = [f dateFromString:cleaned];
			if (!date) continue;
			NSCalendar *calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
			calendar.timeZone = f.timeZone;
			NSDateComponents *c = [calendar components:NSCalendarUnitMonth | NSCalendarUnitDay fromDate:date];
			c.year = [calendar component:NSCalendarUnitYear fromDate:[NSDate date]];
			NSDate *withYear = [calendar dateFromComponents:c];
			if ([withYear timeIntervalSinceNow] > 86400) { c.year -= 1; withYear = [calendar dateFromComponents:c]; }
			return withYear;
		}
	}
	return nil;
}

// Bir öğenin bütün metin yapraklarını (anahtar yoluyla) toplar.
static void BSLeaves(id node, NSString *key, NSMutableArray *out, int depth)
{
	if (depth > 6 || out.count > 61) return;
	if ([node isKindOfClass:[NSString class]] || [node isKindOfClass:[NSNumber class]]) { [out addObject:@[key ?: @"", node]]; return; }
	if ([node isKindOfClass:[NSDictionary class]]) for (id k in node) BSLeaves(node[k], [k description], out, depth + 1);
	else if ([node isKindOfClass:[NSArray class]]) for (id v in node) BSLeaves(v, key, out, depth + 1);
}

// Bir dizi öğesinden sürüm geçmişi kaydı çıkarır: bir sürüm metni + bir tarih (+ varsa not).
static NSDictionary *BSEntryFrom(id element)
{
	if (![element isKindOfClass:[NSDictionary class]]) return nil;
	NSMutableArray *leaves = [NSMutableArray array];
	BSLeaves(element, nil, leaves, 0);
	// Çok alanlı nesneler (uygulamanın kendisi gibi) tek bir sürüm kaydı değildir
	if (leaves.count > 60) return nil;
	NSString *version = nil, *notes = nil;
	NSDate *date = nil;
	// Önce adı belli alanlar
	for (NSArray *leaf in leaves) {
		NSString *k = [leaf[0] lowercaseString];
		id v = leaf[1];
		if (!version && ([k containsString:@"version"] || [k containsString:@"subtitle"] || [k containsString:@"title"])) version = BSVersionFrom([v description]);
		if (!date && ([k containsString:@"date"] || [k containsString:@"time"] || [k containsString:@"subtitle"])) date = BSParseDate(v);
		if ([k containsString:@"note"] || [k isEqualToString:@"text"] || [k containsString:@"body"] || [k containsString:@"description"])
			if ([v isKindOfClass:[NSString class]] && [v length] > notes.length && !BSVersionFrom(v) && !BSParseDate(v)) notes = v;
	}
	// Sonra herhangi bir alan
	for (NSArray *leaf in leaves) {
		id v = leaf[1];
		if (!version && [v isKindOfClass:[NSString class]]) version = BSVersionFrom(v);
		// Adı belli olmayan alanlarda sayılar tarih sayılmaz (kimlik numaraları karışmasın)
		if (!date && [v isKindOfClass:[NSString class]]) date = BSParseDate(v);
	}
	if (!version || !date) return nil;
	NSMutableDictionary *entry = [NSMutableDictionary dictionaryWithObjectsAndKeys:version, @"version", date, @"date", nil];
	if (notes.length) entry[@"notes"] = [notes stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	return entry;
}

// Sürüm geçmişi listesine benzeyen dizileri bulur: en az iki öğesi "sürüm + tarih" taşıyan diziler.
static void BSCollect(id node, NSMutableArray *out, int depth)
{
	if (depth > 60 || out.count > 2000) return;
	if ([node isKindOfClass:[NSArray class]]) {
		NSMutableArray *entries = [NSMutableArray array];
		for (id element in node) { NSDictionary *e = BSEntryFrom(element); if (e) [entries addObject:e]; }
		if (entries.count >= 2 || (entries.count == 1 && [node count] == 1)) [out addObjectsFromArray:entries];
		for (id element in node) BSCollect(element, out, depth + 1);
	} else if ([node isKindOfClass:[NSDictionary class]]) {
		for (id value in [node allValues]) BSCollect(value, out, depth + 1);
	} else if ([node isKindOfClass:[NSString class]] && [node length] > 200) {
		// Gömülü veri bazen JSON metni içinde JSON olarak durur.
		unichar first = [node characterAtIndex:0];
		if (first == '{' || first == '[') {
			id inner = [NSJSONSerialization JSONObjectWithData:[node dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
			if (inner) BSCollect(inner, out, depth + 1);
		}
	}
}

static NSString *BSUnescapeHTML(NSString *text)
{
	NSDictionary *entities = @{@"&quot;": @"\"", @"&#39;": @"'", @"&#x27;": @"'", @"&lt;": @"<", @"&gt;": @">", @"&nbsp;": @" ", @"&amp;": @"&"};
	for (NSString *k in entities) text = [text stringByReplacingOccurrencesOfString:k withString:entities[k]];
	return text;
}

// Gömülü veri yoksa: sayfanın görünen metninden "Sürüm Geçmişi" bölümü okunur
// (her kayıt: sürüm satırı, tarih, not satırları).
+ (NSArray<NSDictionary *> *)entriesFromVisibleText:(NSString *)html
{
	NSString *text = [html stringByReplacingOccurrencesOfString:@"<(script|style)[^>]*>[\\s\\S]*?</\\1>" withString:@" " options:NSRegularExpressionSearch range:NSMakeRange(0, html.length)];
	text = [text stringByReplacingOccurrencesOfString:@"<(br|/p|/div|/li|/h[1-6]|/span|/time|/dt|/dd)[^>]*>" withString:@"\n" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch range:NSMakeRange(0, text.length)];
	text = [text stringByReplacingOccurrencesOfString:@"<[^>]+>" withString:@"" options:NSRegularExpressionSearch range:NSMakeRange(0, text.length)];
	text = BSUnescapeHTML(text);
	NSMutableArray *lines = [NSMutableArray array];
	for (NSString *raw in [text componentsSeparatedByCharactersInSet:[NSCharacterSet newlineCharacterSet]]) {
		NSString *line = [raw stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
		if (line.length) [lines addObject:line];
	}
	NSUInteger start = NSNotFound;
	for (NSUInteger i = 0; i < lines.count; i++) {
		NSString *l = [lines[i] lowercaseString];
		if ([l isEqualToString:@"version history"] || [l isEqualToString:@"sürüm geçmişi"]) { start = i + 1; break; }
	}
	if (start == NSNotFound) return @[];
	NSArray *stops = @[@"ratings & reviews", @"ratings and reviews", @"app privacy", @"information", @"değerlendirmeler ve yorumlar", @"değerlendirme ve yorumlar", @"uygulama gizliliği", @"bilgiler", @"more by this developer", @"you might also like"];
	NSArray *buttons = @[@"more", @"daha fazla", @"devamı", @"selengkapnya", @"see all", @"tümünü gör", @"version history", @"sürüm geçmişi"];

	// Önce bölüm satırlara ayrılır: sürüm satırı (sürüm + varsa aynı satırdaki tarih), tarih satırı, metin satırı.
	NSMutableArray<NSDictionary *> *items = [NSMutableArray array];
	for (NSUInteger i = start; i < lines.count && items.count < 5000; i++) {
		NSString *line = lines[i];
		if ([stops containsObject:line.lowercaseString]) break;
		if ([buttons containsObject:line.lowercaseString]) continue;
		NSArray *words = [line componentsSeparatedByString:@" "];
		NSString *version = BSVersionFrom(line) ?: (words.count >= 2 ? BSVersionFrom(words[0]) : nil);
		NSDate *sameLineDate = (version && words.count >= 2) ? BSParseDate([[words subarrayWithRange:NSMakeRange(1, words.count - 1)] componentsJoinedByString:@" "]) : nil;
		if (version && (sameLineDate || BSVersionFrom(line))) {
			NSMutableDictionary *item = [@{@"kind": @"version", @"version": version} mutableCopy];
			if (sameLineDate) item[@"date"] = sameLineDate;
			[items addObject:item];
			continue;
		}
		NSDate *date = BSParseDate(line);
		if (date) { [items addObject:@{@"kind": @"date", @"date": date}]; continue; }
		[items addObject:@{@"kind": @"text", @"text": line}];
	}

	// Notun sürümden önce mi sonra mı yazıldığı sayfaya göre değişir. Apple'ın sayfasında not, sürüm
	// numarasından ÖNCE gelir: bölüm başlığının hemen ardından metin varsa notlar öncedir.
	BOOL notesBefore = items.count && [items.firstObject[@"kind"] isEqualToString:@"text"];
	NSMutableArray *entries = [NSMutableArray array];
	NSMutableDictionary *current = nil;
	NSMutableArray *noteLines = [NSMutableArray array];
	for (NSDictionary *item in items) {
		NSString *kind = item[@"kind"];
		if ([kind isEqualToString:@"version"]) {
			if (notesBefore) {
				current = [NSMutableDictionary dictionaryWithObject:item[@"version"] forKey:@"version"];
				if (noteLines.count) current[@"notes"] = [noteLines componentsJoinedByString:@"\n"];
				if (item[@"date"]) current[@"date"] = item[@"date"];
				[entries addObject:current];
				[noteLines removeAllObjects];
			} else {
				if (current && noteLines.count) current[@"notes"] = [noteLines componentsJoinedByString:@"\n"];
				current = [NSMutableDictionary dictionaryWithObject:item[@"version"] forKey:@"version"];
				if (item[@"date"]) current[@"date"] = item[@"date"];
				[entries addObject:current];
				[noteLines removeAllObjects];
			}
		} else if ([kind isEqualToString:@"date"]) {
			// Tarih kendi sürümüne aittir: sürümün hemen ardından gelir
			if (current && !current[@"date"] && (notesBefore || !noteLines.count)) current[@"date"] = item[@"date"];
		} else {
			[noteLines addObject:item[@"text"]];
		}
	}
	// Notlar sonra geliyorsa sonuncunun notu da eklenir; önce geliyorsa kalan metin başka bölüme aittir.
	if (!notesBefore && current && noteLines.count) current[@"notes"] = [noteLines componentsJoinedByString:@"\n"];
	[BSiTunesVersions log:@"Sayfa metni: %lu sürüm, notlar sürümden %@", (unsigned long)entries.count, notesBefore ? @"önce" : @"sonra"];
	NSMutableArray *dated = [NSMutableArray array];
	for (NSDictionary *e in entries) if (e[@"date"]) [dated addObject:e];
	return dated;
}

+ (NSArray<NSDictionary *> *)entriesFromHTML:(NSString *)html source:(NSString **)source
{
	NSMutableArray *found = [NSMutableArray array];
	NSUInteger scriptCount = 0, jsonCount = 0;
	NSRegularExpression *scripts = [NSRegularExpression regularExpressionWithPattern:@"<script([^>]*)>([\\s\\S]*?)</script>" options:0 error:nil];
	NSMutableArray *scriptInfo = [NSMutableArray array];
	for (NSTextCheckingResult *m in [scripts matchesInString:html options:0 range:NSMakeRange(0, html.length)]) {
		scriptCount++;
		NSString *attributes = [html substringWithRange:[m rangeAtIndex:1]];
		NSString *body = [[html substringWithRange:[m rangeAtIndex:2]] stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
		if (body.length < 50) continue;
		unichar first = [body characterAtIndex:0];
		if (first != '{' && first != '[') continue;
		id json = [NSJSONSerialization JSONObjectWithData:[body dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
		if (!json) json = [NSJSONSerialization JSONObjectWithData:[BSUnescapeHTML(body) dataUsingEncoding:NSUTF8StringEncoding] options:0 error:nil];
		if (!json) continue;
		jsonCount++;
		NSUInteger before = found.count;
		BSCollect(json, found, 0);
		[scriptInfo addObject:[NSString stringWithFormat:@"%@ (%lu KB, %lu kayıt)", [attributes stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]], (unsigned long)body.length / 1024, (unsigned long)(found.count - before)]];
	}
	NSString *how = @"gömülü veri";
	if (!found.count) { [found addObjectsFromArray:[self entriesFromVisibleText:html]]; how = @"sayfa metni"; }
	[BSiTunesVersions log:@"App Store sayfası: %lu script, %lu JSON (%@); %lu kayıt (%@)", (unsigned long)scriptCount, (unsigned long)jsonCount,
	          [scriptInfo componentsJoinedByString:@"; "], (unsigned long)found.count, how];
	if (source) *source = how;

	return [self mergedEntries:found];
}

// Aynı sürüm birden çok yerde geçebilir: ilk gelenin tarihi, en uzun not kalır. Yeniden eskiye sıralanır.
+ (NSArray<NSDictionary *> *)mergedEntries:(NSArray<NSDictionary *> *)found
{
	NSMutableArray<NSMutableDictionary *> *unique = [NSMutableArray array];
	NSMutableDictionary<NSString *, NSMutableDictionary *> *byVersion = [NSMutableDictionary dictionary];
	for (NSDictionary *raw in found) {
		NSDictionary *e = raw;
		NSString *notes = e[@"notes"];
		if ([notes isKindOfClass:[NSString class]]) {
			NSString *trimmed = [notes stringByReplacingOccurrencesOfString:@"\\s*\\n\\s*(more|daha fazla|devamı|selengkapnya)\\s*$" withString:@"" options:NSRegularExpressionSearch | NSCaseInsensitiveSearch range:NSMakeRange(0, notes.length)];
			if (trimmed.length != notes.length) { NSMutableDictionary *m = [e mutableCopy]; m[@"notes"] = trimmed; e = m; }
		}
		NSMutableDictionary *existing = byVersion[e[@"version"]];
		if (!existing) { existing = [e mutableCopy]; byVersion[e[@"version"]] = existing; [unique addObject:existing]; continue; }
		// İlk gelen (Apple katalog API'si) tamdır; sayfadaki kısaltılmış olabilir
		if (!existing[@"date"] && e[@"date"]) existing[@"date"] = e[@"date"];
		if (![existing[@"notes"] length] && [e[@"notes"] length]) existing[@"notes"] = e[@"notes"];
	}
	[unique sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
		NSDate *da = a[@"date"], *db = b[@"date"];
		if (da && db) return [db compare:da];
		if (da) return NSOrderedAscending;
		if (db) return NSOrderedDescending;
		return NSOrderedSame;
	}];
	return unique;
}

#pragma mark - Apple katalog API'si (tam sürüm geçmişi)

// apps.apple.com sayfası tam sürüm geçmişini Apple'ın kendi katalog API'sinden alır; sayfanın
// kullandığı erişim anahtarı (JWT) sayfada ya da sayfanın JS dosyasında durur. Aynısını yapıyoruz.
static NSString *BSFindToken(NSString *text)
{
	if (!text.length) return nil;
	NSString *decoded = [text stringByRemovingPercentEncoding] ?: text;
	static NSRegularExpression *re;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ re = [NSRegularExpression regularExpressionWithPattern:@"eyJ[A-Za-z0-9_-]{10,}\\.eyJ[A-Za-z0-9_-]{20,}\\.[A-Za-z0-9_-]{20,}" options:0 error:nil]; });
	for (NSTextCheckingResult *m in [re matchesInString:decoded options:0 range:NSMakeRange(0, decoded.length)]) {
		NSString *token = [decoded substringWithRange:m.range];
		// Süresi dolmamış olmalı
		NSString *payload = [token componentsSeparatedByString:@"."][1];
		payload = [[payload stringByReplacingOccurrencesOfString:@"-" withString:@"+"] stringByReplacingOccurrencesOfString:@"_" withString:@"/"];
		while (payload.length % 4) payload = [payload stringByAppendingString:@"="];
		NSData *data = [[NSData alloc] initWithBase64EncodedString:payload options:0];
		NSDictionary *claims = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
		if (![claims isKindOfClass:[NSDictionary class]]) continue;
		double exp = [claims[@"exp"] doubleValue];
		if (exp && exp < [[NSDate date] timeIntervalSince1970] + 60) continue;
		return token;
	}
	return nil;
}

static NSString *const kBSTokenKey = @"BSAppStoreWebToken";

static NSData *BSSyncGet(NSURLRequest *request, NSInteger *statusOut)
{
	__block NSData *result = nil;
	__block NSInteger status = 0;
	dispatch_semaphore_t sem = dispatch_semaphore_create(0);
	[[[NSURLSession sharedSession] dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
		if ([response isKindOfClass:[NSHTTPURLResponse class]]) status = ((NSHTTPURLResponse *)response).statusCode;
		result = data;
		dispatch_semaphore_signal(sem);
	}] resume];
	dispatch_semaphore_wait(sem, dispatch_time(DISPATCH_TIME_NOW, (int64_t)(25 * NSEC_PER_SEC)));
	if (statusOut) *statusOut = status;
	return result;
}

static NSMutableURLRequest *BSWebRequest(NSURL *url)
{
	NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
	request.timeoutInterval = 20;
	[request setValue:@"Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15" forHTTPHeaderField:@"User-Agent"];
	[request setValue:[BSLocalization currentLanguage] forHTTPHeaderField:@"Accept-Language"];
	return request;
}

// Arka planda çağrılır. Sayfada anahtar yoksa sayfanın JS dosyalarına bakılır; bulunan anahtar saklanır.
+ (NSString *)tokenFromPage:(NSString *)html
{
	NSString *token = BSFindToken(html);
	if (token) { [[NSUserDefaults standardUserDefaults] setObject:token forKey:kBSTokenKey]; return token; }
	NSString *saved = [[NSUserDefaults standardUserDefaults] stringForKey:kBSTokenKey];
	if ((token = BSFindToken(saved))) return token;
	if (!html.length) return nil;
	NSRegularExpression *scripts = [NSRegularExpression regularExpressionWithPattern:@"<script[^>]+src=\"([^\"]+\\.js)\"" options:NSRegularExpressionCaseInsensitive error:nil];
	NSUInteger tried = 0;
	for (NSTextCheckingResult *m in [scripts matchesInString:html options:0 range:NSMakeRange(0, html.length)]) {
		if (tried++ >= 6) break;
		NSURL *url = [NSURL URLWithString:[html substringWithRange:[m rangeAtIndex:1]] relativeToURL:[NSURL URLWithString:@"https://apps.apple.com/"]];
		if (!url || ![url.host hasSuffix:@"apple.com"]) continue;
		NSData *data = BSSyncGet(BSWebRequest(url.absoluteURL), NULL);
		NSString *js = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
		if ((token = BSFindToken(js))) {
			[[NSUserDefaults standardUserDefaults] setObject:token forKey:kBSTokenKey];
			[BSiTunesVersions log:@"App Store erişim anahtarı JS dosyasında bulundu: %@", url.lastPathComponent];
			return token;
		}
	}
	return nil;
}

+ (NSArray<NSDictionary *> *)catalogEntriesForAppId:(long long)appId country:(NSString *)country token:(NSString *)token
{
	if (!token.length) return nil;
	NSString *language = [BSLocalization currentLanguage] ?: @"en";
	for (NSString *host in @[@"amp-api-edge.apps.apple.com", @"amp-api.apps.apple.com"]) {
		NSString *link = [NSString stringWithFormat:@"https://%@/v1/catalog/%@/apps/%lld?platform=web&additionalPlatforms=appletv,ipad,iphone,mac,realityDevice,watch&extend=versionHistory&l=%@", host, country.lowercaseString, appId, language];
		NSMutableURLRequest *request = BSWebRequest([NSURL URLWithString:link]);
		[request setValue:[@"Bearer " stringByAppendingString:token] forHTTPHeaderField:@"Authorization"];
		[request setValue:@"https://apps.apple.com" forHTTPHeaderField:@"Origin"];
		[request setValue:@"https://apps.apple.com/" forHTTPHeaderField:@"Referer"];
		NSInteger status = 0;
		NSData *data = BSSyncGet(request, &status);
		id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
		NSMutableArray *found = [NSMutableArray array];
		if (json) BSCollect(json, found, 0);
		[BSiTunesVersions log:@"App Store katalog API (%@): HTTP %ld, %lu kayıt", host, (long)status, (unsigned long)found.count];
		if (status == 401 || status == 403) { [[NSUserDefaults standardUserDefaults] removeObjectForKey:kBSTokenKey]; return nil; }
		if (found.count) return found;
	}
	return nil;
}

+ (void)fetchHistoryForAppId:(long long)appId completion:(void (^)(NSArray<NSDictionary *> *, NSString *))completion
{
	if (appId <= 0) { completion(nil, nil); return; }
	NSArray *cached = [self cachedHistoryForAppId:appId];
	if (cached) { completion(cached, nil); return; }
	NSString *key = BSCacheKey(appId);
	NSString *country = [BSStore storeCountry];
	NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://apps.apple.com/%@/app/id%lld?platform=iphone", country, appId]];
	NSMutableURLRequest *request = BSWebRequest(url);
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		NSInteger status = 0;
		NSData *data = BSSyncGet(request, &status);
		NSString *html = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
		NSArray *pageEntries = (status == 200 && html) ? [self entriesFromHTML:html source:NULL] : nil;
		// Teşhis için son okunan sayfa saklanır: Documents/BaklavaStore/appstore-page.html
		if (html) {
			NSString *folder = [BSIPALibrary directory].stringByDeletingLastPathComponent;
			[[NSFileManager defaultManager] createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
			[data writeToFile:[folder stringByAppendingPathComponent:@"appstore-page.html"] atomically:YES];
		}
		// Sayfa geçmişin yalnızca bir kısmını taşır; tamamı Apple'ın katalog API'sinden gelir.
		NSArray *apiEntries = status == 404 ? nil : [self catalogEntriesForAppId:appId country:country token:[self tokenFromPage:html]];
		// Apple'ın katalog cevabı varsa doğrudur: notlar oradan gelir, sayfadan yalnızca orada olmayan sürümler eklenir.
		NSMutableArray *all = [NSMutableArray arrayWithArray:apiEntries ?: @[]];
		for (NSDictionary *e in pageEntries ?: @[]) {
			BOOL known = NO;
			for (NSDictionary *a in apiEntries) if ([a[@"version"] isEqualToString:e[@"version"]]) { known = YES; break; }
			if (!known) [all addObject:e];
		}
		NSArray *entries = all.count ? [self mergedEntries:all] : nil;
		[BSiTunesVersions log:@"App Store sürüm geçmişi: %lld (%@) HTTP %ld, sayfa %lu + API %lu = %lu sürüm", appId, country, (long)status,
		          (unsigned long)pageEntries.count, (unsigned long)apiEntries.count, (unsigned long)entries.count];
		NSString *problem = nil;
		if (!html && !entries.count) problem = BSL(@"The App Store page couldn't be loaded.");
		else if (status == 404) problem = BSL(@"The app isn't on the App Store of the chosen country.");
		else if (!entries.count) problem = BSL(@"The App Store page has no version history for this app.");
		if (entries.count) {
			@synchronized (self) {
				if (!BSHistoryCache) BSHistoryCache = [NSMutableDictionary dictionary];
				BSHistoryCache[key] = entries;
			}
		}
		dispatch_async(dispatch_get_main_queue(), ^{ completion(entries, problem); });
	});
}

@end
