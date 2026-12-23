#import "BSLocalization.h"

NSString *const BSLanguageDidChangeNotification = @"BSLanguageDidChangeNotification";
static NSString *const kBSLanguageKey = @"BSLanguage";

static NSString *bs_language = nil;
static NSDictionary<NSString *, NSString *> *bs_table = nil;

@implementation BSLocalization

+ (NSString *)pathForLanguage:(NSString *)language
{
	return [[NSBundle mainBundle] pathForResource:[@"Localizable-" stringByAppendingString:language] ofType:@"strings"];
}

+ (NSArray<NSString *> *)availableLanguages
{
	NSMutableArray *list = [NSMutableArray arrayWithObject:@"en"];
	NSArray *files = [[NSFileManager defaultManager] contentsOfDirectoryAtPath:[NSBundle mainBundle].bundlePath error:nil];
	for (NSString *name in files) {
		if (![name hasPrefix:@"Localizable-"] || ![name hasSuffix:@".strings"]) continue;
		NSString *code = [[name substringFromIndex:@"Localizable-".length] stringByDeletingPathExtension];
		if (code.length && ![list containsObject:code]) [list addObject:code];
	}
	return list;
}

+ (NSString *)preferredLanguage
{
	NSString *lang = [[NSUserDefaults standardUserDefaults] stringForKey:kBSLanguageKey];
	return lang.length ? lang : nil;
}

+ (NSString *)resolveLanguage
{
	NSArray *available = [self availableLanguages];
	NSString *chosen = [self preferredLanguage];
	if (chosen && [available containsObject:chosen]) return chosen;
	// Otomatik: cihazın tercih ettiği dillerden ilk bulunan
	for (NSString *pref in [NSLocale preferredLanguages]) {
		NSString *code = [[pref componentsSeparatedByCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"-_"]] firstObject].lowercaseString;
		if ([available containsObject:code]) return code;
	}
	return @"en";
}

+ (void)loadIfNeeded
{
	@synchronized (self) {
		if (bs_language) return;
		bs_language = [self resolveLanguage];
		NSDictionary *table = nil;
		if (![bs_language isEqualToString:@"en"]) {
			NSString *path = [self pathForLanguage:bs_language];
			NSData *data = path ? [NSData dataWithContentsOfFile:path] : nil;
			id plist = data ? [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil] : nil;
			if ([plist isKindOfClass:[NSDictionary class]]) table = plist;
		}
		bs_table = table ?: @{};
	}
}

+ (NSString *)currentLanguage
{
	[self loadIfNeeded];
	return bs_language;
}

+ (void)setPreferredLanguage:(NSString *)language
{
	NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
	if (language.length) [d setObject:language forKey:kBSLanguageKey];
	else [d removeObjectForKey:kBSLanguageKey];
	@synchronized (self) {
		bs_language = nil;
		bs_table = nil;
	}
	[self loadIfNeeded];
	[[NSNotificationCenter defaultCenter] postNotificationName:BSLanguageDidChangeNotification object:nil];
}

+ (NSString *)displayNameForLanguage:(NSString *)language
{
	NSString *name = [[NSLocale localeWithLocaleIdentifier:language] localizedStringForLanguageCode:language];
	if (name.length == 0) return language;
	return [[name substringToIndex:1].uppercaseString stringByAppendingString:[name substringFromIndex:1]];
}

+ (NSString *)lookup:(NSString *)key
{
	[self loadIfNeeded];
	NSString *value = nil;
	@synchronized (self) { value = bs_table[key]; }
	return [value isKindOfClass:[NSString class]] && value.length ? value : key;
}

@end

NSString *BSL(NSString *key)
{
	if (key.length == 0) return key;
	return [BSLocalization lookup:key];
}

// Tarihler "1 Ocak 2000" biçiminde, ay adı uygulamanın diliyle yazılır.
static NSDateFormatter *BSDateFormatterFor(BOOL utc, int withTime)   // 0: gün, 1: saat:dakika, 2: saniyeli
{
	static NSMutableDictionary<NSString *, NSDateFormatter *> *cache;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ cache = [NSMutableDictionary dictionary]; });
	NSString *language = [BSLocalization currentLanguage] ?: @"en";
	NSString *key = [NSString stringWithFormat:@"%@|%d|%d", language, utc, withTime];
	@synchronized (cache) {
		NSDateFormatter *f = cache[key];
		if (f) return f;
		f = [NSDateFormatter new];
		NSDictionary *locales = @{@"tr": @"tr_TR", @"en": @"en_GB", @"id": @"id_ID"};
		f.locale = [NSLocale localeWithLocaleIdentifier:locales[language] ?: language];
		f.calendar = [NSCalendar calendarWithIdentifier:NSCalendarIdentifierGregorian];
		f.timeZone = utc ? [NSTimeZone timeZoneForSecondsFromGMT:0] : [NSTimeZone localTimeZone];
		f.dateFormat = withTime == 2 ? @"d MMMM yyyy HH:mm:ss" : (withTime ? @"d MMMM yyyy HH:mm" : @"d MMMM yyyy");
		cache[key] = f;
		return f;
	}
}

NSString *BSDateText(NSDate *date)
{
	if (![date isKindOfClass:[NSDate class]]) return nil;
	NSDateFormatter *f = BSDateFormatterFor(YES, 0);
	@synchronized (f) { return [f stringFromDate:date]; }
}

NSString *BSLocalDateText(NSDate *date, BOOL withTime)
{
	if (![date isKindOfClass:[NSDate class]]) return nil;
	NSDateFormatter *f = BSDateFormatterFor(NO, withTime ? 1 : 0);
	@synchronized (f) { return [f stringFromDate:date]; }
}

NSString *BSDateTimeText(NSDate *date)
{
	if (![date isKindOfClass:[NSDate class]]) return nil;
	NSDateFormatter *f = BSDateFormatterFor(NO, 2);
	@synchronized (f) { return [f stringFromDate:date]; }
}
