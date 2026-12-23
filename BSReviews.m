#import "BSReviews.h"
#import "BSLocalization.h"
#import "BSiTunesVersions.h"
#import "BSStore.h"
#import <UIKit/UIKit.h>

@implementation BSReviews

+ (NSUInteger)maxPages { return 10; }

static NSString *BSLabel(id node)
{
	if ([node isKindOfClass:[NSArray class]]) {
		// Bazı akışlarda içerik hem düz metin hem HTML olarak gelir: düz metin seçilir
		for (id item in node) if ([item isKindOfClass:[NSDictionary class]] && [[item valueForKeyPath:@"attributes.type"] isEqual:@"text"]) return BSLabel(item);
		return BSLabel([node firstObject]);
	}
	if (![node isKindOfClass:[NSDictionary class]]) return nil;
	id label = node[@"label"];
	return [label isKindOfClass:[NSString class]] ? label : nil;
}

+ (void)fetchReviewsForAppId:(long long)appId country:(NSString *)country sort:(BSReviewSort)sort page:(NSUInteger)page
                  completion:(void (^)(NSArray<NSDictionary *> *, NSString *))completion
{
	page = MAX(1, MIN(page, [self maxPages]));
	NSString *link = [NSString stringWithFormat:@"https://itunes.apple.com/%@/rss/customerreviews/page=%lu/id=%lld/sortby=%@/json",
	                  country.lowercaseString, (unsigned long)page, appId, sort == BSReviewSortHelpful ? @"mosthelpful" : @"mostrecent"];
	NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:[NSURL URLWithString:link]];
	request.timeoutInterval = 20;
	request.cachePolicy = NSURLRequestReloadIgnoringLocalCacheData;
	[[[NSURLSession sharedSession] dataTaskWithRequest:request completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
		NSInteger status = [response isKindOfClass:[NSHTTPURLResponse class]] ? ((NSHTTPURLResponse *)response).statusCode : 0;
		id json = data ? [NSJSONSerialization JSONObjectWithData:data options:0 error:nil] : nil;
		NSMutableArray *reviews = nil;
		NSString *problem = nil;
		if (!data) problem = error.localizedDescription ?: BSL(@"Couldn't connect to the App Store.");
		else if (![json isKindOfClass:[NSDictionary class]]) problem = BSLF(@"The App Store didn't return reviews (HTTP %ld).", (long)status);
		else {
			reviews = [NSMutableArray array];
			id entries = [json valueForKeyPath:@"feed.entry"];
			if ([entries isKindOfClass:[NSDictionary class]]) entries = @[entries];
			NSISO8601DateFormatter *iso = [NSISO8601DateFormatter new];
			for (NSDictionary *e in [entries isKindOfClass:[NSArray class]] ? entries : @[]) {
				if (![e isKindOfClass:[NSDictionary class]]) continue;
				NSString *rating = BSLabel(e[@"im:rating"]);
				if (!rating.length) continue;   // eski akışlarda ilk öğe uygulamanın kendisi
				NSMutableDictionary *r = [NSMutableDictionary dictionary];
				r[@"rating"] = @(rating.integerValue);
				r[@"id"] = BSLabel(e[@"id"]) ?: [NSUUID UUID].UUIDString;
				id author = e[@"author"];
				r[@"author"] = BSLabel([author isKindOfClass:[NSDictionary class]] ? author[@"name"] : nil) ?: @"";
				r[@"title"] = BSLabel(e[@"title"]) ?: @"";
				r[@"body"] = BSLabel(e[@"content"]) ?: @"";
				NSString *version = BSLabel(e[@"im:version"]);
				if (version.length) r[@"version"] = version;
				NSString *updated = BSLabel(e[@"updated"]);
				NSDate *date = updated ? [iso dateFromString:updated] : nil;
				if (date) r[@"date"] = date;
				r[@"voteSum"] = @(BSLabel(e[@"im:voteSum"]).integerValue);
				r[@"voteCount"] = @(BSLabel(e[@"im:voteCount"]).integerValue);
				[reviews addObject:r];
			}
		}
		[BSiTunesVersions log:@"Yorumlar: %lld (%@) sayfa %lu, HTTP %ld, %lu yorum", appId, country, (unsigned long)page, (long)status, (unsigned long)reviews.count];
		dispatch_async(dispatch_get_main_queue(), ^{ completion(reviews, problem); });
	}] resume];
}

#pragma mark - Yorum gönderme

static NSString *const kBSMyReviewsKey = @"BSMyReviews";

+ (NSDictionary *)myReviewForAppId:(long long)appId
{
	NSDictionary *all = [[NSUserDefaults standardUserDefaults] dictionaryForKey:kBSMyReviewsKey];
	id r = all[[NSString stringWithFormat:@"%lld", appId]];
	return [r isKindOfClass:[NSDictionary class]] ? r : nil;
}

+ (void)rememberReview:(NSDictionary *)review forAppId:(long long)appId
{
	NSMutableDictionary *all = [[[NSUserDefaults standardUserDefaults] dictionaryForKey:kBSMyReviewsKey] mutableCopy] ?: [NSMutableDictionary dictionary];
	all[[NSString stringWithFormat:@"%lld", appId]] = review;
	[[NSUserDefaults standardUserDefaults] setObject:all forKey:kBSMyReviewsKey];
}

static NSString *BSFormEncode(NSDictionary<NSString *, NSString *> *fields)
{
	NSMutableCharacterSet *allowed = [[NSCharacterSet URLQueryAllowedCharacterSet] mutableCopy];
	[allowed removeCharactersInString:@"&=+?/;:@,$"];
	NSMutableArray *parts = [NSMutableArray array];
	for (NSString *k in fields) [parts addObject:[NSString stringWithFormat:@"%@=%@", k, [fields[k] stringByAddingPercentEncodingWithAllowedCharacters:allowed]]];
	return [parts componentsJoinedByString:@"&"];
}

static id BSParseAnswer(NSData *data)
{
	if (!data.length) return nil;
	id obj = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
	if (!obj) obj = [NSPropertyListSerialization propertyListWithData:data options:0 format:NULL error:nil];
	return obj;
}

// Apple'ın cevabından sonuç: hata alanı varsa başarısız, yoksa HTTP 2xx başarılı sayılır.
static BOOL BSReviewAnswerOK(NSInteger status, NSData *data, NSString *problem, NSString **message)
{
	if (problem) { *message = problem; return NO; }
	id answer = BSParseAnswer(data);
	if ([answer isKindOfClass:[NSDictionary class]]) {
		NSDictionary *d = answer;
		NSString *text = nil;
		for (NSString *k in @[@"customerMessage", @"errorMessage", @"userMessage", @"message", @"dialog.message", @"error.message"]) {
			id v = [d valueForKeyPath:k];
			if ([v isKindOfClass:[NSString class]] && [v length]) { text = v; break; }
		}
		BOOL failed = d[@"failureType"] != nil || d[@"errorCode"] != nil || d[@"error"] != nil || ([d[@"status"] respondsToSelector:@selector(integerValue)] && [d[@"status"] integerValue] != 0);
		if (failed) { *message = text ?: BSLF(@"Apple didn't accept it (HTTP %ld).", (long)status); return NO; }
		if (text) *message = text;
	}
	if (status < 200 || status >= 300) { *message = BSLF(@"Apple didn't accept it (HTTP %ld).", (long)status); return NO; }
	return YES;
}

+ (void)submitReviewForAppId:(long long)appId rating:(NSInteger)rating title:(NSString *)title body:(NSString *)body nickname:(NSString *)nickname
                  completion:(void (^)(BOOL, NSString *))completion
{
	rating = MAX(1, MIN(rating, 5));
	NSString *country = [[BSStore storeCountry] lowercaseString] ?: @"us";
	// 1) Apple'ın bu uygulama için verdiği yorum adresleri (cihazın oturumuyla)
	NSURL *infoURL = [NSURL URLWithString:[NSString stringWithFormat:@"https://itunes.apple.com/%@/customer-reviews/id%lld?dataOnly=true&displayable-kind=11", country, appId]];
	[BSiTunesVersions sendStoreRequest:@"Yorum adresleri" URL:infoURL method:@"GET" headers:@{@"Accept": @"application/json"} body:nil completion:^(NSInteger status, NSData *data, NSString *problem) {
		id info = BSParseAnswer(data);
		NSString *saveURL = [info isKindOfClass:[NSDictionary class]] && [info[@"saveUserReviewUrl"] isKindOfClass:[NSString class]] ? info[@"saveUserReviewUrl"]
			: @"https://userpub.itunes.apple.com/WebObjects/MZUserPublishing.woa/wa/saveUserReview?displayable-kind=11";
		NSString *rateURL = [info isKindOfClass:[NSDictionary class]] && [info[@"clickToRateUrl"] isKindOfClass:[NSString class]] ? info[@"clickToRateUrl"]
			: [NSString stringWithFormat:@"https://userpub.itunes.apple.com/WebObjects/MZUserPublishing.woa/wa/userRateContent?displayable-kind=11&id=%lld", appId];
		NSString *trimmedTitle = [title stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
		NSString *trimmedBody = [body stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]] ?: @"";
		NSMutableDictionary *saved = [@{@"rating": @(rating), @"title": trimmedTitle, @"body": trimmedBody, @"date": [NSDate date]} mutableCopy];
		if (nickname.length) saved[@"nickname"] = nickname;

		void (^done)(BOOL, NSString *) = ^(BOOL ok, NSString *message) {
			if (ok) [self rememberReview:saved forAppId:appId];
			completion(ok, message);
		};

		// 2a) Sadece yıldız
		if (!trimmedTitle.length && !trimmedBody.length) {
			NSString *link = [rateURL stringByAppendingFormat:@"%@rating=%ld", [rateURL containsString:@"?"] ? @"&" : @"?", (long)rating];
			[BSiTunesVersions sendStoreRequest:@"Yıldız (GET)" URL:[NSURL URLWithString:link] method:@"GET" headers:nil body:nil completion:^(NSInteger st, NSData *d, NSString *pr) {
				NSString *message = nil;
				if (BSReviewAnswerOK(st, d, pr, &message)) { done(YES, message); return; }
				NSData *form = [BSFormEncode(@{@"id": [NSString stringWithFormat:@"%lld", appId], @"rating": [NSString stringWithFormat:@"%ld", (long)rating]}) dataUsingEncoding:NSUTF8StringEncoding];
				[BSiTunesVersions sendStoreRequest:@"Yıldız (POST)" URL:[NSURL URLWithString:rateURL] method:@"POST" headers:@{@"Content-Type": @"application/x-www-form-urlencoded"} body:form completion:^(NSInteger st2, NSData *d2, NSString *pr2) {
					NSString *message2 = nil;
					BOOL ok = BSReviewAnswerOK(st2, d2, pr2, &message2);
					done(ok, message2 ?: message);
				}];
			}];
			return;
		}

		// 2b) Yorum: önce form, olmazsa JSON
		NSMutableDictionary *fields = [@{@"id": [NSString stringWithFormat:@"%lld", appId], @"adamId": [NSString stringWithFormat:@"%lld", appId],
		                                 @"displayable-kind": @"11", @"rating": [NSString stringWithFormat:@"%ld", (long)rating],
		                                 @"title": trimmedTitle, @"body": trimmedBody} mutableCopy];
		if (nickname.length) fields[@"nickname"] = nickname;
		NSData *form = [BSFormEncode(fields) dataUsingEncoding:NSUTF8StringEncoding];
		[BSiTunesVersions sendStoreRequest:@"Yorum (form)" URL:[NSURL URLWithString:saveURL] method:@"POST" headers:@{@"Content-Type": @"application/x-www-form-urlencoded"} body:form completion:^(NSInteger st, NSData *d, NSString *pr) {
			NSString *message = nil;
			if (BSReviewAnswerOK(st, d, pr, &message)) { done(YES, message); return; }
			NSMutableDictionary *json = [fields mutableCopy];
			json[@"adamId"] = @(appId);
			json[@"rating"] = @(rating);
			[json removeObjectForKey:@"displayable-kind"];
			NSData *jsonBody = [NSJSONSerialization dataWithJSONObject:json options:0 error:nil];
			[BSiTunesVersions sendStoreRequest:@"Yorum (JSON)" URL:[NSURL URLWithString:saveURL] method:@"POST" headers:@{@"Content-Type": @"application/json"} body:jsonBody completion:^(NSInteger st2, NSData *d2, NSString *pr2) {
				NSString *message2 = nil;
				BOOL ok = BSReviewAnswerOK(st2, d2, pr2, &message2);
				done(ok, message2 ?: message);
			}];
		}];
	}];
}

+ (void)openWriteReviewForAppId:(long long)appId completion:(void (^)(BOOL))completion
{
	NSURL *url = [NSURL URLWithString:[NSString stringWithFormat:@"itms-apps://apps.apple.com/app/id%lld?action=write-review", appId]];
	[[UIApplication sharedApplication] openURL:url options:@{} completionHandler:^(BOOL success) {
		if (completion) completion(success);
	}];
}

+ (NSString *)starsForRating:(double)rating
{
	NSMutableString *stars = [NSMutableString string];
	for (int i = 1; i <= 5; i++) [stars appendString:rating >= i - 0.25 ? @"★" : @"☆"];
	return stars;
}

@end
