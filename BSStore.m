#import "BSStore.h"
#import "BSLocalization.h"
#import "BSPrivate.h"
#import "BSIPALibrary.h"
#import "BSiTunesVersions.h"
#import "BSIconLoader.h"
#import <dlfcn.h>
#import <UIKit/UIKit.h>


static void BSMain(void (^block)(void))
{
	if ([NSThread isMainThread]) block();
	else dispatch_async(dispatch_get_main_queue(), block);
}

// itunes search/lookup sonucunu BaklavaStore'un kullandığı sade sözlüğe çevirir.
static NSDictionary *BSAppFromResult(NSDictionary *r)
{
	if (![r isKindOfClass:[NSDictionary class]]) return nil;
	long long appId = [r[@"trackId"] respondsToSelector:@selector(longLongValue)] ? [r[@"trackId"] longLongValue] : 0;
	NSString *bundleId = [r[@"bundleId"] isKindOfClass:[NSString class]] ? r[@"bundleId"] : nil;
	if (appId <= 0 || bundleId.length == 0) return nil;

	NSMutableDictionary *app = [NSMutableDictionary dictionary];
	app[@"appId"] = @(appId);
	app[@"bundleId"] = bundleId;
	app[@"name"] = [r[@"trackName"] isKindOfClass:[NSString class]] ? r[@"trackName"] : bundleId;
	NSString *artwork = r[@"artworkUrl100"] ?: r[@"artworkUrl60"];
	if ([artwork isKindOfClass:[NSString class]]) app[@"artworkURL"] = artwork;
	if ([r[@"sellerName"] isKindOfClass:[NSString class]]) app[@"seller"] = r[@"sellerName"];
	if ([r[@"version"] isKindOfClass:[NSString class]]) app[@"version"] = r[@"version"];
	double price = [r[@"price"] respondsToSelector:@selector(doubleValue)] ? [r[@"price"] doubleValue] : 0;
	app[@"paid"] = @(price > 0);
	if (price > 0 && [r[@"formattedPrice"] isKindOfClass:[NSString class]]) app[@"price"] = r[@"formattedPrice"];
	// Uygulama sayfası için (hepsi Apple'ın arama servisinden)
	if ([r[@"averageUserRating"] respondsToSelector:@selector(doubleValue)]) app[@"rating"] = @([r[@"averageUserRating"] doubleValue]);
	if ([r[@"userRatingCount"] respondsToSelector:@selector(longLongValue)]) app[@"ratingCount"] = @([r[@"userRatingCount"] longLongValue]);
	if ([r[@"contentAdvisoryRating"] isKindOfClass:[NSString class]]) app[@"ageRating"] = r[@"contentAdvisoryRating"];
	if ([r[@"primaryGenreName"] isKindOfClass:[NSString class]]) app[@"genre"] = r[@"primaryGenreName"];
	if ([r[@"fileSizeBytes"] respondsToSelector:@selector(longLongValue)]) app[@"sizeBytes"] = @([r[@"fileSizeBytes"] longLongValue]);
	if ([r[@"releaseNotes"] isKindOfClass:[NSString class]]) app[@"releaseNotes"] = r[@"releaseNotes"];
	if ([r[@"currentVersionReleaseDate"] isKindOfClass:[NSString class]]) app[@"versionDate"] = r[@"currentVersionReleaseDate"];
	if ([r[@"minimumOsVersion"] isKindOfClass:[NSString class]]) app[@"minOS"] = r[@"minimumOsVersion"];
	if ([r[@"trackViewUrl"] isKindOfClass:[NSString class]]) app[@"storeURL"] = r[@"trackViewUrl"];
	if ([r[@"artworkUrl512"] isKindOfClass:[NSString class]]) app[@"artworkURL512"] = r[@"artworkUrl512"];
	if (app[@"artworkURL"]) app[@"artworkURL512"] = BSArtworkURLWithSize(app[@"artworkURL512"] ?: app[@"artworkURL"], 512);
	// Ekran görüntüleri, diller, desteklenen cihazlar ve açıklama (uygulama sayfası)
	NSArray *(^strings)(id) = ^NSArray *(id value) {
		if (![value isKindOfClass:[NSArray class]]) return nil;
		NSMutableArray *out = [NSMutableArray array];
		for (id v in value) if ([v isKindOfClass:[NSString class]] && [v length]) [out addObject:v];
		return out.count ? out : nil;
	};
	if (strings(r[@"screenshotUrls"])) app[@"screenshots"] = strings(r[@"screenshotUrls"]);
	if (strings(r[@"ipadScreenshotUrls"])) app[@"ipadScreenshots"] = strings(r[@"ipadScreenshotUrls"]);
	if (strings(r[@"languageCodesISO2A"])) app[@"languages"] = strings(r[@"languageCodesISO2A"]);
	if (strings(r[@"supportedDevices"])) app[@"devices"] = strings(r[@"supportedDevices"]);
	if ([r[@"description"] isKindOfClass:[NSString class]] && [r[@"description"] length]) app[@"appDescription"] = r[@"description"];
	// Bilgiler (iTunes arama servisinin cevabı aynen): yenilikler notu ve tarihi Güncellemeler'de de gösterilir.
	return app;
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

+ (NSURLSessionDataTask *)getJSON:(NSURL *)url completion:(void (^)(id json, NSString *errorMessage))completion
{
	NSURLRequest *request = [NSURLRequest requestWithURL:url cachePolicy:NSURLRequestReloadIgnoringLocalCacheData timeoutInterval:20];
	NSURLSessionDataTask *task = [[NSURLSession sharedSession] dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
		// İptal edilen istekler (ör. arama metni değişti) sessizce yok sayılır.
		if (error.code == NSURLErrorCancelled) return;
		if (error) { BSMain(^{ completion(nil, error.localizedDescription); }); return; }
		NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)response).statusCode : 200;
		if (status != 200) {
			BSMain(^{ completion(nil, [NSString stringWithFormat:BSL(@"Server error (HTTP %ld)"), (long)status]); });
			return;
		}
		NSError *jsonError = nil;
		id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:&jsonError] : nil;
		if (![json isKindOfClass:[NSDictionary class]]) {
			BSMain(^{ completion(nil, BSL(@"Invalid response from the server.")); });
			return;
		}
		BSMain(^{ completion(json, nil); });
	}];
	[task resume];
	return task;
}

static NSString *const kBSStoreCountryKey = @"BSStoreCountry";

+ (NSString *)storeCountry
{
	// Kullanıcı bir ülke seçtiyse o; yoksa cihazın bölgesi (country belirtilmezse Apple ABD mağazasını kullanır).
	NSString *chosen = [self preferredStoreCountry];
	if (chosen) return chosen;
	NSString *country = [[NSLocale currentLocale] objectForKey:NSLocaleCountryCode];
	return country.length == 2 ? country.lowercaseString : @"us";
}

+ (NSString *)preferredStoreCountry
{
	NSString *value = [[NSUserDefaults standardUserDefaults] stringForKey:kBSStoreCountryKey];
	return value.length == 2 ? value.lowercaseString : nil;
}

+ (void)setPreferredStoreCountry:(NSString *)country
{
	if (country.length == 2) [[NSUserDefaults standardUserDefaults] setObject:country.lowercaseString forKey:kBSStoreCountryKey];
	else [[NSUserDefaults standardUserDefaults] removeObjectForKey:kBSStoreCountryKey];
}

+ (NSArray<NSString *> *)selectableStoreCountries
{
	return @[@"tr", @"us", @"gb", @"de", @"fr", @"it", @"es", @"nl", @"se", @"pl", @"ru", @"ua", @"az", @"jp", @"cn", @"hk", @"tw",
	         @"kr", @"in", @"id", @"th", @"vn", @"ph", @"au", @"ca", @"mx", @"br", @"ar", @"sa", @"ae", @"eg", @"za"];
}

+ (NSURLSessionDataTask *)searchAppStore:(NSString *)term completion:(void (^)(NSArray<NSDictionary *> *, NSString *))completion
{
	NSString *trimmed = [term stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
	if (trimmed.length == 0) { BSMain(^{ completion(@[], nil); }); return nil; }

	NSURLComponents *components = [NSURLComponents componentsWithString:@"https://itunes.apple.com/search"];
	components.queryItems = @[
		[NSURLQueryItem queryItemWithName:@"term" value:trimmed],
		[NSURLQueryItem queryItemWithName:@"country" value:[self storeCountry]],
		[NSURLQueryItem queryItemWithName:@"media" value:@"software"],
		[NSURLQueryItem queryItemWithName:@"entity" value:@"software"],
		[NSURLQueryItem queryItemWithName:@"limit" value:@"25"]
	];
	return [self getJSON:components.URL completion:^(NSDictionary *json, NSString *errorMessage) {
		if (errorMessage) { completion(nil, errorMessage); return; }
		NSArray *results = json[@"results"];
		if (![results isKindOfClass:[NSArray class]]) { completion(@[], nil); return; }

		NSMutableArray *apps = [NSMutableArray array];
		NSMutableSet *seen = [NSMutableSet set];
		for (NSDictionary *r in results) {
			if (![r isKindOfClass:[NSDictionary class]]) continue;
			NSDictionary *app = BSAppFromResult(r);
			if (!app || [seen containsObject:app[@"appId"]]) continue;
			[seen addObject:app[@"appId"]];
			[apps addObject:app];
		}
		completion(apps, nil);
	}];
}

+ (void)lookupAppIdForBundleId:(NSString *)bundleId completion:(void (^)(long long, NSString *))completion
{
	[self lookupAppForBundleId:bundleId completion:^(NSDictionary *info, NSString *errorMessage) {
		completion(info ? [info[@"appId"] longLongValue] : 0, errorMessage);
	}];
}

+ (void)lookupAppForBundleId:(NSString *)bundleId completion:(void (^)(NSDictionary *, NSString *))completion
{
	NSURLComponents *components = [NSURLComponents componentsWithString:@"https://itunes.apple.com/lookup"];
	components.queryItems = @[
		[NSURLQueryItem queryItemWithName:@"bundleId" value:bundleId ?: @""],
		[NSURLQueryItem queryItemWithName:@"country" value:[self storeCountry]],
		[NSURLQueryItem queryItemWithName:@"limit" value:@"1"],
		[NSURLQueryItem queryItemWithName:@"media" value:@"software"]
	];
	NSURL *url = components.URL;
	[self getJSON:url completion:^(NSDictionary *json, NSString *errorMessage) {
		if (errorMessage) { completion(nil, errorMessage); return; }
		NSArray *results = json[@"results"];
		NSDictionary *app = [results isKindOfClass:[NSArray class]] && results.count ? BSAppFromResult(results[0]) : nil;
		if (!app) {
			completion(nil, BSL(@"This app wasn't found on the App Store (it may be a system app or belong to another region)."));
			return;
		}
		completion(app, nil);
	}];
}

+ (long long)installedAppIdForBundleId:(NSString *)bundleId
{
	if (bundleId.length == 0) return 0;
	Class proxyClass = NSClassFromString(@"LSApplicationProxy");
	LSApplicationProxy *proxy = [proxyClass respondsToSelector:@selector(applicationProxyForIdentifier:)] ? [proxyClass applicationProxyForIdentifier:bundleId] : nil;
	NSString *appPath = proxy.bundleURL.path;
	if (!appPath) return 0;
	NSDictionary *meta = [NSDictionary dictionaryWithContentsOfFile:[appPath.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"iTunesMetadata.plist"]];
	return [meta[@"itemId"] respondsToSelector:@selector(longLongValue)] ? [meta[@"itemId"] longLongValue] : 0;
}

+ (void)lookupAppForAppId:(long long)appId completion:(void (^)(NSDictionary *, NSString *))completion
{
	NSURLComponents *components = [NSURLComponents componentsWithString:@"https://itunes.apple.com/lookup"];
	components.queryItems = @[
		[NSURLQueryItem queryItemWithName:@"id" value:[NSString stringWithFormat:@"%lld", appId]],
		[NSURLQueryItem queryItemWithName:@"country" value:[self storeCountry]]
	];
	[self getJSON:components.URL completion:^(NSDictionary *json, NSString *errorMessage) {
		if (errorMessage) { completion(nil, errorMessage); return; }
		NSArray *results = json[@"results"];
		NSDictionary *app = [results isKindOfClass:[NSArray class]] && results.count ? BSAppFromResult(results[0]) : nil;
		completion(app, app ? nil : BSL(@"This app wasn't found on the App Store (it may be a system app or belong to another region)."));
	}];
}

+ (void)lookupAppsForAppIds:(NSArray<NSNumber *> *)appIds completion:(void (^)(NSDictionary<NSNumber *, NSDictionary *> *))completion
{
	[self lookupAppsForAppIds:appIds country:[self storeCountry] completion:completion];
}

+ (void)lookupAppsForAppIds:(NSArray<NSNumber *> *)appIds country:(NSString *)country completion:(void (^)(NSDictionary<NSNumber *, NSDictionary *> *))completion
{
	[self lookupAppsForAppIds:appIds country:country checkedCompletion:^(NSDictionary<NSNumber *, NSDictionary *> *apps, NSSet<NSNumber *> *checked) {
		completion(apps);
	}];
}

+ (void)lookupAppsForAppIds:(NSArray<NSNumber *> *)appIds country:(NSString *)country checkedCompletion:(void (^)(NSDictionary<NSNumber *, NSDictionary *> *, NSSet<NSNumber *> *))completion
{
	if (country.length != 2) country = [self storeCountry];
	NSMutableDictionary *found = [NSMutableDictionary dictionary];
	NSMutableSet *checked = [NSMutableSet set];
	if (appIds.count == 0) { BSMain(^{ completion(found, checked); }); return; }

	// itunes lookup bir istekte en fazla ~150 ID kabul eder; parça parça sorulur.
	dispatch_group_t group = dispatch_group_create();
	const NSUInteger chunk = 100;
	for (NSUInteger start = 0; start < appIds.count; start += chunk) {
		NSArray *part = [appIds subarrayWithRange:NSMakeRange(start, MIN(chunk, appIds.count - start))];
		NSURLComponents *components = [NSURLComponents componentsWithString:@"https://itunes.apple.com/lookup"];
		components.queryItems = @[
			[NSURLQueryItem queryItemWithName:@"id" value:[part componentsJoinedByString:@","]],
			[NSURLQueryItem queryItemWithName:@"country" value:country]
		];
		dispatch_group_enter(group);
		[self getJSON:components.URL completion:^(NSDictionary *json, NSString *errorMessage) {
			NSArray *results = json[@"results"];
			if ([results isKindOfClass:[NSArray class]]) {
				// Bu parça cevap aldı: içinde olmayan ID'ler bu ülkenin mağazasında yok demektir.
				@synchronized (found) { [checked addObjectsFromArray:part]; }
				for (NSDictionary *r in results) {
					NSMutableDictionary *app = [BSAppFromResult(r) mutableCopy];
					if (app) { app[@"country"] = country; @synchronized (found) { found[app[@"appId"]] = app; } }
				}
			}
			dispatch_group_leave(group);
		}];
	}
	dispatch_group_notify(group, dispatch_get_main_queue(), ^{ completion(found, checked); });
}

#pragma mark - Sürüm listesi (sadece iTunes)

+ (void)fetchVersionsForAppId:(long long)appId completion:(void (^)(NSArray<NSDictionary *> *, NSString *))completion
{
	[self fetchVersionsForAppId:appId bundleId:nil completion:^(NSArray<NSDictionary *> *versions, NSString *note, NSString *errorMessage) {
		completion(versions, errorMessage);
	}];
}

+ (void)fetchVersionsForAppId:(long long)appId bundleId:(NSString *)bundleId completion:(void (^)(NSArray<NSDictionary *> *, NSString *, NSString *))completion
{
	[BSiTunesVersions fetchVersionIdsForAppId:appId completion:^(NSArray<NSNumber *> *ids, NSString *latest, long long latestId, NSString *problem) {
		if (ids.count == 0) {
			completion(nil, nil, problem ?: BSL(@"The App Store didn't return a version list."));
			return;
		}
		NSMutableSet *all = [NSMutableSet setWithArray:ids];
		if (latestId > 0) [all addObject:@(latestId)];
		NSArray *sorted = [all.allObjects sortedArrayUsingSelector:@selector(compare:)];   // eskiden yeniye

		NSMutableArray *versions = [NSMutableArray arrayWithCapacity:sorted.count];
		for (NSNumber *vid in sorted) {
			NSMutableDictionary *entry = [NSMutableDictionary dictionary];
			entry[@"external_identifier"] = vid;
			NSDictionary *info = [BSiTunesVersions cachedInfoForAppId:appId versionId:vid.longLongValue];
			if (info[@"version"]) entry[@"bundle_version"] = info[@"version"];
			if (info[@"build"]) entry[@"build"] = info[@"build"];
			if (info[@"released"]) entry[@"released"] = info[@"released"];
			if (info[@"uploaded"]) entry[@"uploaded"] = info[@"uploaded"];
			if (info[@"dateSource"]) entry[@"dateSource"] = info[@"dateSource"];
			if (info[@"size"]) entry[@"size"] = info[@"size"];
			if (!entry[@"bundle_version"] && vid.longLongValue == latestId && latest.length) entry[@"bundle_version"] = latest;
			[versions addObject:entry];
		}
		completion(versions, BSLF(@"%lu versions from iTunes.", (unsigned long)versions.count), nil);
	}];
}

+ (BOOL)loadStoreKitUI
{
	if (NSClassFromString(@"SKUIItemStateCenter")) return YES;
	dlopen("/System/Library/PrivateFrameworks/StoreKitUI.framework/StoreKitUI", RTLD_NOW);
	return NSClassFromString(@"SKUIItemStateCenter") != nil;
}

// Bir nesnenin kısa açıklaması (günlük için)
static NSString *BSShortDescription(id obj)
{
	NSString *text = [[obj description] stringByReplacingOccurrencesOfString:@"\n" withString:@" "];
	return text.length > 700 ? [[text substringToIndex:700] stringByAppendingString:@"…"] : (text ?: @"nil");
}

// Nesnede key varsa değerini döndürür (yoksa nil; KVC istisnası atmaz)
static id BSValue(id obj, NSString *key)
{
	if (!obj || ![obj respondsToSelector:NSSelectorFromString(key)]) return nil;
	@try { return [obj valueForKey:key]; } @catch (NSException *e) { return nil; }
}

// App Store'un satın alma cevabından hata çıkarır. Hata yoksa nil.
// Her ayrıntı günlüğe yazılır: başarısız kurulumların nedeni buradan bulunur.
static NSString *BSPurchaseProblem(id result)
{
	NSArray *items = [result isKindOfClass:[NSArray class]] ? result : (result ? @[result] : @[]);
	[BSiTunesVersions log:@"kurulum: cevap %@ (%lu öğe)", result ? NSStringFromClass([result class]) : @"nil", (unsigned long)items.count];
	NSString *problem = nil;
	for (id item in items) {
		[BSiTunesVersions log:@"kurulum: öğe %@: %@", NSStringFromClass([item class]), BSShortDescription(item)];
		NSError *error = [item isKindOfClass:[NSError class]] ? item : nil;
		if (!error) {
			id value = BSValue(item, @"error");
			if ([value isKindOfClass:[NSError class]]) error = value;
		}
		if (error) {
			[BSiTunesVersions log:@"kurulum: hata %@ (%ld) %@ %@", error.domain, (long)error.code, error.localizedDescription, BSShortDescription(error.userInfo)];
			if (!problem) problem = error.localizedDescription.length ? error.localizedDescription : [NSString stringWithFormat:@"%@ (%ld)", error.domain, (long)error.code];
		}
		id downloads = BSValue(item, @"downloadIdentifiers");
		NSUInteger downloadCount = [downloads isKindOfClass:[NSArray class]] ? [downloads count] : 0;
		if ([downloads isKindOfClass:[NSArray class]]) [BSiTunesVersions log:@"kurulum: %lu indirme başlatıldı", (unsigned long)downloadCount];
		id response = BSValue(item, @"responseDictionary") ?: BSValue(item, @"rawResponseDictionary");
		if ([response isKindOfClass:[NSDictionary class]]) {
			NSDictionary *dict = response;
			NSString *failure = dict[@"failureType"] ? [dict[@"failureType"] description] : nil;
			NSString *message = [dict[@"customerMessage"] isKindOfClass:[NSString class]] ? dict[@"customerMessage"] : nil;
			NSDictionary *dialog = [dict[@"dialog"] isKindOfClass:[NSDictionary class]] ? dict[@"dialog"] : nil;
			if (!message && [dialog[@"message"] isKindOfClass:[NSString class]]) message = dialog[@"message"];
			[BSiTunesVersions log:@"kurulum: App Store cevabı failureType=%@ mesaj=%@ anahtarlar=%@", failure ?: @"-", message ?: @"-",
			                      [[dict.allKeys sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@","]];
			// Hata: failureType varsa; ya da hiç indirme başlamadıysa ve App Store bir mesaj gösterdiyse.
			if (!problem && (failure.length || (downloadCount == 0 && dialog && message.length)))
				problem = message.length ? message : BSLF(@"The App Store returned error %@.", failure);
		}
	}
	return problem;
}

+ (void)downloadAppId:(long long)appId versionId:(long long)versionId completion:(void (^)(NSString *))completion
{
	if (appId <= 0) { BSMain(^{ completion(BSL(@"Invalid app ID.")); }); return; }
	if (![self loadStoreKitUI]) {
		[BSiTunesVersions log:@"kurulum: StoreKitUI yüklenemedi"];
		BSMain(^{ completion(BSL(@"Couldn't load StoreKitUI. BaklavaStore must be installed with TrollStore or a jailbreak package manager (Sileo, Zebra).")); });
		return;
	}

	NSString *adamId = [NSString stringWithFormat:@"%lld", appId];
	NSMutableString *buyParams = [NSMutableString stringWithFormat:@"productType=C&price=0&salableAdamId=%@&pricingParameters=pricingParameter", adamId];
	if (versionId > 0) [buyParams appendFormat:@"&appExtVrsId=%lld", versionId];
	[buyParams appendString:@"&clientBuyId=1&installed=0&trolled=1"];
	[BSiTunesVersions log:@"--- Kurulum isteği: uygulama %lld, sürüm %lld (iOS %@)", appId, versionId, [UIDevice currentDevice].systemVersion];

	// completion sadece bir kez çağrılsın (cevap ya da zaman aşımı)
	__block BOOL finished = NO;
	void (^finish)(NSString *) = ^(NSString *problem) {
		BSMain(^{
			if (finished) return;
			finished = YES;
			completion(problem);
		});
	};

	BSMain(^{
		@try {
			id offer = [[NSClassFromString(@"SKUIItemOffer") alloc] initWithLookupDictionary:@{@"buyParams": buyParams}];
			id item = [[NSClassFromString(@"SKUIItem") alloc] initWithLookupDictionary:@{@"_itemOffer": adamId}];
			[item setValue:offer forKey:@"_itemOffer"];
			[item setValue:@"iosSoftware" forKey:@"_itemKindString"];
			if (versionId > 0) [item setValue:@(versionId) forKey:@"_versionIdentifier"];

			id center = [NSClassFromString(@"SKUIItemStateCenter") defaultCenter];
			id context = [NSClassFromString(@"SKUIClientContext") defaultContext];
			if (!center || !offer || !item) {
				[BSiTunesVersions log:@"kurulum: StoreKitUI nesneleri oluşturulamadı (center=%@ offer=%@ item=%@)", center ? @"var" : @"yok", offer ? @"var" : @"yok", item ? @"var" : @"yok"];
				finish(BSL(@"Couldn't prepare the App Store request on this iOS version."));
				return;
			}
			id purchases = [center _newPurchasesWithItems:@[item]];
			[BSiTunesVersions log:@"kurulum: istek gönderiliyor (%@)", purchases ? NSStringFromClass([purchases class]) : @"satın alma nesnesi yok"];
			[center _performPurchases:purchases hasBundlePurchase:NO withClientContext:context completionBlock:^(id result) {
				finish(BSPurchaseProblem(result));
			}];
			// Cevap hiç gelmezse bekleme ekranı açık kalmasın (şifre sorulursa diye süre uzun).
			dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(90 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
				if (finished) return;
				[BSiTunesVersions log:@"kurulum: App Store 90 saniyede cevap vermedi"];
				finish(BSL(@"The App Store didn't answer the install request. Check the home screen; if nothing is downloading, try again."));
			});
		} @catch (NSException *exception) {
			[BSiTunesVersions log:@"kurulum: istisna %@: %@", exception.name, exception.reason];
			finish([NSString stringWithFormat:BSL(@"Couldn't start the download: %@"), exception.reason]);
		}
	});
}

@end
