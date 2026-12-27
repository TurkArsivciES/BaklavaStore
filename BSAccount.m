#import "BSAccount.h"
#import "BSiTunesVersions.h"
#import <dlfcn.h>

// --- Eski iOS: StoreServices (gizli) ---
@interface SSAccountStore : NSObject
+ (instancetype)defaultStore;
- (id)activeAccount;
@end

// --- Yeni iOS: Accounts framework ---
// Sınıflara NSClassFromString ile ulaşıyoruz; böylece Accounts.framework'e bağlanma
// zorunluluğu olmuyor. Çağrılar id üzerinden gidiyor, sadece arayüzü tanıtıyoruz.
@interface ACAccountStore : NSObject
- (id)accountTypeWithAccountTypeIdentifier:(NSString *)identifier;
- (NSArray *)accountsWithAccountType:(id)type;
@end
@interface ACAccount : NSObject
@property (nonatomic, readonly) NSString *username;
@property (nonatomic, readonly) NSString *userFullName;
@end

// StoreKit (genel API): cihazın App Store mağazası
@interface SKStorefront : NSObject
@property (nonatomic, readonly) NSString *countryCode;
@property (nonatomic, readonly) NSString *identifier;
@end
@interface SKPaymentQueue : NSObject
+ (instancetype)defaultQueue;
@end

@implementation BSAccount

#pragma mark - Kaynaklar

// StoreServices hesap nesnesi
+ (id)ssAccount
{
	Class cls = NSClassFromString(@"SSAccountStore");
	if (![cls respondsToSelector:@selector(defaultStore)]) return nil;
	@try {
		id store = [cls defaultStore];
		return [store respondsToSelector:@selector(activeAccount)] ? [store activeAccount] : nil;
	} @catch (NSException *e) {
		[BSiTunesVersions log:@"hesap: StoreServices okunamadı (%@)", e.reason];
		return nil;
	}
}

// Accounts framework'ten App Store / iTunes hesabı
+ (id)acAccount
{
	// Framework yüklü değilse sınıf bulunmaz; bir kez yüklemeyi dene
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		if (!NSClassFromString(@"ACAccountStore"))
			dlopen("/System/Library/Frameworks/Accounts.framework/Accounts", RTLD_LAZY);
	});
	Class cls = NSClassFromString(@"ACAccountStore");
	if (!cls) return nil;
	@try {
		id store = [[cls alloc] init];
		for (NSString *typeId in @[@"com.apple.account.AppleAccount", @"com.apple.account.iTunesStore"]) {
			id type = [store accountTypeWithAccountTypeIdentifier:typeId];
			if (!type) continue;
			for (id account in [store accountsWithAccountType:type]) {
				NSString *user = [self readKey:@"username" from:account];
				NSString *name = [self readKey:@"userFullName" from:account];
				if (user.length || name.length) return account;
			}
		}
	} @catch (NSException *e) {
		[BSiTunesVersions log:@"hesap: Accounts okunamadı (%@)", e.reason];
	}
	return nil;
}

+ (NSString *)readKey:(NSString *)key from:(id)obj
{
	if (!obj || !key || ![obj respondsToSelector:NSSelectorFromString(key)]) return nil;
	id value = nil;
	@try { value = [obj valueForKey:key]; } @catch (NSException *e) { return nil; }
	if ([value isKindOfClass:[NSNumber class]]) value = [value stringValue];
	return ([value isKindOfClass:[NSString class]] && [value length]) ? value : nil;
}

#pragma mark - Tek seferde topla (kısa süreli önbellek)

// Bir tablo yenilemesi birkaç erişimci çağırıyor; hepsinde baştan okumamak için
// ~2 saniyelik önbellek. Giriş/çıkış sonrası ekran zaten yeniden yükleniyor.
+ (NSDictionary *)info
{
	static NSDictionary *cache;
	static NSTimeInterval cacheTime;
	NSTimeInterval now = [NSDate timeIntervalSinceReferenceDate];
	if (cache && now - cacheTime < 2.0) return cache;

	NSMutableDictionary *d = [NSMutableDictionary dictionary];

	// 1) Accounts framework (yeni iOS)
	id ac = [self acAccount];
	if (ac) {
		NSString *user = [self readKey:@"username" from:ac];
		NSString *name = [self readKey:@"userFullName" from:ac];
		if (user) d[@"appleId"] = user;
		if (name) d[@"name"] = name;
		NSString *sf = [self readKey:@"storefront" from:ac] ?: [self readKey:@"aa_storefront" from:ac];
		if (sf) d[@"storefront"] = sf;
	}

	// 2) StoreServices (eski iOS) — eksikleri tamamla
	if (!d[@"appleId"] || !d[@"name"] || !d[@"storefront"]) {
		id ss = [self ssAccount];
		if (!d[@"appleId"]) { NSString *v = [self readKey:@"accountName" from:ss]; if (v) d[@"appleId"] = v; }
		if (!d[@"name"]) {
			NSString *first = [self readKey:@"firstName" from:ss], *last = [self readKey:@"lastName" from:ss];
			NSString *full = [[NSString stringWithFormat:@"%@ %@", first ?: @"", last ?: @""]
			                  stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
			if (full.length) d[@"name"] = full;
		}
		if (!d[@"storefront"]) { NSString *v = [self readKey:@"storeFrontIdentifier" from:ss]; if (v) d[@"storefront"] = v; }
	}

	// 3) StoreKit SKStorefront (genel API): storefront'u en güvenilir buradan al
	if (!d[@"storefront"] || !d[@"storefrontCountry"]) {
		if (!NSClassFromString(@"SKPaymentQueue"))
			dlopen("/System/Library/Frameworks/StoreKit.framework/StoreKit", RTLD_LAZY);
		Class q = NSClassFromString(@"SKPaymentQueue");
		if (q) {
			@try {
				id queue = [q performSelector:@selector(defaultQueue)];
				id sf = [queue valueForKey:@"storefront"];
				NSString *ident = [self readKey:@"identifier" from:sf];
				NSString *country = [self readKey:@"countryCode" from:sf];
				if (ident.length && !d[@"storefront"]) d[@"storefront"] = ident;
				if (country.length) d[@"storefrontCountry"] = country;
			} @catch (NSException *e) {
				[BSiTunesVersions log:@"hesap: SKStorefront okunamadı (%@)", e.reason];
			}
		}
	}

	cache = d;
	cacheTime = now;
	return d;
}

#pragma mark - Erişimciler

+ (BSAccountState)state { return [self info][@"appleId"] ? BSAccountStateSignedIn : BSAccountStateUnknown; }
+ (BOOL)isSignedIn { return [self state] == BSAccountStateSignedIn; }
+ (NSString *)appleId { return [self info][@"appleId"]; }
+ (NSString *)displayName { return [self info][@"name"]; }

+ (NSString *)maskedAppleId
{
	NSString *email = [self appleId];
	if (!email.length) return nil;
	NSRange at = [email rangeOfString:@"@"];
	if (at.location == NSNotFound || at.location == 0) return [[email substringToIndex:1] stringByAppendingString:@"•••"];
	return [NSString stringWithFormat:@"%@•••%@", [email substringToIndex:1], [email substringFromIndex:at.location]];
}

// "143480-32,29" → "143480"
+ (NSString *)storefrontId
{
	NSString *raw = [self info][@"storefront"];
	if (!raw.length) return nil;
	NSScanner *scanner = [NSScanner scannerWithString:raw];
	long long value = 0;
	return [scanner scanLongLong:&value] && value > 0 ? [NSString stringWithFormat:@"%lld", value] : nil;
}

+ (NSString *)countryCode
{
	static NSDictionary *map;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		// Apple'ın mağaza kimlikleri (storefront)
		map = @{@"143441": @"us", @"143480": @"tr", @"143444": @"gb", @"143443": @"de", @"143442": @"fr", @"143450": @"it",
		        @"143454": @"es", @"143452": @"nl", @"143456": @"se", @"143457": @"no", @"143458": @"dk", @"143447": @"fi",
		        @"143445": @"at", @"143459": @"ch", @"143446": @"be", @"143449": @"ie", @"143453": @"pt", @"143448": @"gr",
		        @"143478": @"pl", @"143489": @"cz", @"143482": @"hu", @"143487": @"ro", @"143526": @"bg", @"143492": @"ua",
		        @"143469": @"ru", @"143568": @"az", @"143517": @"kz", @"143462": @"jp", @"143466": @"kr", @"143465": @"cn",
		        @"143463": @"hk", @"143470": @"tw", @"143464": @"sg", @"143473": @"my", @"143475": @"th", @"143476": @"id",
		        @"143474": @"ph", @"143471": @"vn", @"143467": @"in", @"143477": @"pk", @"143460": @"au", @"143461": @"nz",
		        @"143455": @"ca", @"143468": @"mx", @"143503": @"br", @"143505": @"ar", @"143483": @"cl", @"143501": @"co",
		        @"143507": @"pe", @"143479": @"sa", @"143481": @"ae", @"143491": @"il", @"143516": @"eg", @"143472": @"za",
		        @"143561": @"ng", @"143493": @"kw", @"143498": @"qa", @"143559": @"bh", @"143562": @"om", @"143528": @"jo",
		        @"143497": @"lb", @"143620": @"ma", @"143563": @"dz", @"143536": @"tn", @"143615": @"ge", @"143524": @"am",
		        @"143566": @"uz", @"143565": @"by", @"143558": @"is", @"143521": @"lt", @"143519": @"lv", @"143518": @"ee",
		        @"143499": @"sk", @"143494": @"hr", @"143500": @"si", @"143535": @"rs", @"143557": @"cy", @"143451": @"lu"};
	});
	NSString *sf = [self storefrontId];
	return sf ? map[sf] : nil;
}

// SKStorefront'tan gelen 3 harfli ülke kodu (ör. "TUR"); kimlik eşlemesi tutmazsa yedek gösterim.
+ (NSString *)storefrontCountryCode
{
	NSString *c = [self info][@"storefrontCountry"];
	return c.length ? c : nil;
}

// Cihazın iTunes isteklerinde kullandığı GUID (sağlam okuyucu BSiTunesVersions'da).
+ (NSString *)deviceGUID
{
	return [BSiTunesVersions deviceGUID];
}

@end
