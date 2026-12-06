#import "BSStore.h"
#import "BSPrivate.h"
#import <dlfcn.h>

// Sürüm geçmişi sunucusu (MuffinStore'un kullandığı ile aynı).
static NSString *const kBSVersionServer = @"https://apis.bilin.eu.org/history/";

static void BSMain(void (^block)(void))
{
	if ([NSThread isMainThread]) block();
	else dispatch_async(dispatch_get_main_queue(), block);
}

@implementation BSStore

+ (long long)appIdFromLink:(NSString *)link
{
	if (link.length == 0) return 0;
	NSString *trimmed = [link stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];

	// Sadece rakamdan oluşuyorsa doğrudan ID kabul et.
	NSCharacterSet *nonDigits = [[NSCharacterSet decimalDigitCharacterSet] invertedSet];
	if ([trimmed rangeOfCharacterFromSet:nonDigits].location == NSNotFound)
		return [trimmed longLongValue];

	// "/id123456" kalıbını ara (uygulama adındaki "id" harflerine takılmaz).
	NSRegularExpression *regex = [NSRegularExpression regularExpressionWithPattern:@"/id(\\d+)" options:0 error:nil];
	NSTextCheckingResult *match = [regex firstMatchInString:trimmed options:0 range:NSMakeRange(0, trimmed.length)];
	if (!match || match.numberOfRanges < 2) return 0;
	return [[trimmed substringWithRange:[match rangeAtIndex:1]] longLongValue];
}

+ (void)getJSON:(NSURL *)url completion:(void (^)(id json, NSString *errorMessage))completion
{
	NSURLRequest *request = [NSURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:20];
	[[[NSURLSession sharedSession] dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
		if (error) { BSMain(^{ completion(nil, error.localizedDescription); }); return; }
		NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)response).statusCode : 200;
		if (status != 200) {
			BSMain(^{ completion(nil, [NSString stringWithFormat:@"Sunucu hatası (HTTP %ld)", (long)status]); });
			return;
		}
		NSError *jsonError = nil;
		id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError] : nil;
		if (![json isKindOfClass:[NSDictionary class]]) {
			BSMain(^{ completion(nil, @"Sunucudan geçersiz yanıt geldi."); });
			return;
		}
		BSMain(^{ completion(json, nil); });
	}] resume];
}

+ (void)lookupAppIdForBundleId:(NSString *)bundleId completion:(void (^)(long long, NSString *))completion
{
	NSString *encoded = [bundleId stringByAddingPercentEncodingWithAllowedCharacters:[NSCharacterSet URLQueryAllowedCharacterSet]];
	// country belirtmeden ABD mağazası kullanılır; cihazın bölgesini ekliyoruz.
	NSString *country = [[NSLocale currentLocale] objectForKey:NSLocaleCountryCode] ?: @"us";
	NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"https://itunes.apple.com/lookup?bundleId=%@&country=%@&limit=1&media=software", encoded, country.lowercaseString]];
	[self getJSON:url completion:^(NSDictionary *json, NSString *errorMessage) {
		if (errorMessage) { completion(0, errorMessage); return; }
		NSArray *results = json[@"results"];
		if (![results isKindOfClass:[NSArray class]] || results.count == 0) {
			completion(0, @"Bu uygulama App Store'da bulunamadı (sistem uygulaması ya da başka bölgeye ait olabilir).");
			return;
		}
		completion([results[0][@"trackId"] longLongValue], nil);
	}];
}

+ (void)fetchVersionsForAppId:(long long)appId completion:(void (^)(NSArray<NSDictionary *> *, NSString *))completion
{
	NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"%@%lld", kBSVersionServer, appId]];
	[self getJSON:url completion:^(NSDictionary *json, NSString *errorMessage) {
		if (errorMessage) { completion(nil, errorMessage); return; }
		NSArray *versions = json[@"data"];
		if (![versions isKindOfClass:[NSArray class]] || versions.count == 0) {
			completion(nil, @"Sunucuda bu uygulamanın sürüm kaydı yok. Sürüm ID'sini elle girmeyi dene.");
			return;
		}
		completion(versions, nil);
	}];
}

+ (BOOL)loadStoreKitUI
{
	if (NSClassFromString(@"SKUIItemStateCenter")) return YES;
	dlopen("/System/Library/PrivateFrameworks/StoreKitUI.framework/StoreKitUI", RTLD_NOW);
	return NSClassFromString(@"SKUIItemStateCenter") != nil;
}

+ (void)downloadAppId:(long long)appId versionId:(long long)versionId completion:(void (^)(NSString *))completion
{
	if (appId <= 0) { BSMain(^{ completion(@"Geçersiz uygulama ID'si."); }); return; }
	if (![self loadStoreKitUI]) { BSMain(^{ completion(@"StoreKitUI yüklenemedi. Uygulama TrollStore ile mi kuruldu?"); }); return; }

	NSString *adamId = [NSString stringWithFormat:@"%lld", appId];
	NSMutableString *buyParams = [NSMutableString stringWithFormat:@"productType=C&price=0&salableAdamId=%@&pricingParameters=pricingParameter", adamId];
	if (versionId > 0) [buyParams appendFormat:@"&appExtVrsId=%lld", versionId];
	[buyParams appendString:@"&clientBuyId=1&installed=0&trolled=1"];

	BSMain(^{
		@try {
			id offer = [[NSClassFromString(@"SKUIItemOffer") alloc] initWithLookupDictionary:@{@"buyParams": buyParams}];
			id item = [[NSClassFromString(@"SKUIItem") alloc] initWithLookupDictionary:@{@"_itemOffer": adamId}];
			[item setValue:offer forKey:@"_itemOffer"];
			[item setValue:@"iosSoftware" forKey:@"_itemKindString"];
			if (versionId > 0) [item setValue:@(versionId) forKey:@"_versionIdentifier"];

			id center = [NSClassFromString(@"SKUIItemStateCenter") defaultCenter];
			id context = [NSClassFromString(@"SKUIClientContext") defaultContext];
			id purchases = [center _newPurchasesWithItems:@[item]];
			[center _performPurchases:purchases hasBundlePurchase:NO withClientContext:context completionBlock:^(id result) {
				BSMain(^{ completion(nil); });
			}];
		} @catch (NSException *exception) {
			completion([NSString stringWithFormat:@"İndirme başlatılamadı: %@", exception.reason]);
		}
	});
}

@end
