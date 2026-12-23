#import "BSIconLoader.h"
#import "BSPrivate.h"

@interface UIImage (BSIconLoaderPrivate)
+ (UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)bundleIdentifier format:(int)format scale:(CGFloat)scale;
@end

static NSCache *BSIconCache(void)
{
	static NSCache *cache;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		cache = [NSCache new];
		cache.countLimit = 300;
	});
	return cache;
}

// Apple'ın simge adresleri boyutu adında taşır (".../100x100bb.jpg"). Küçük boyut ekranda bulanık
// görünür: adres en az 256 piksellik sürüme çevrilir (Apple her boyutu verir).
NSString *BSArtworkURLWithSize(NSString *urlString, NSInteger pixels)
{
	if (urlString.length == 0 || [urlString rangeOfString:@"mzstatic.com"].location == NSNotFound) return urlString;
	static NSRegularExpression *pattern;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ pattern = [NSRegularExpression regularExpressionWithPattern:@"/([0-9]+)x([0-9]+)(bb|sr)?(-[0-9]+)?\\.(jpg|jpeg|png|webp)$" options:0 error:nil]; });
	NSTextCheckingResult *match = [pattern firstMatchInString:urlString options:0 range:NSMakeRange(0, urlString.length)];
	if (!match) return urlString;
	return [urlString stringByReplacingCharactersInRange:match.range withString:[NSString stringWithFormat:@"/%ldx%ldbb.png", (long)pixels, (long)pixels]];
}

static NSString *BSSharpURL(NSString *urlString)
{
	if (urlString.length == 0) return urlString;
	static NSRegularExpression *size;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ size = [NSRegularExpression regularExpressionWithPattern:@"/([0-9]+)x[0-9]+[a-z]*(-[0-9]+)?\\.(jpg|jpeg|png|webp)$" options:0 error:nil]; });
	NSTextCheckingResult *match = [size firstMatchInString:urlString options:0 range:NSMakeRange(0, urlString.length)];
	if (!match || [[urlString substringWithRange:[match rangeAtIndex:1]] integerValue] >= 256) return urlString;
	return BSArtworkURLWithSize(urlString, 256);
}

UIImage *BSCachedRemoteIcon(NSString *urlString)
{
	urlString = BSSharpURL(urlString);
	if (urlString.length == 0) return nil;
	return [BSIconCache() objectForKey:urlString];
}

UIImage *BSPlaceholderIcon(void)
{
	static UIImage *image;
	static dispatch_once_t once;
	dispatch_once(&once, ^{
		// 40x40 açık gri kare: simge yüklenirken satırlar kaymasın diye.
		UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(40, 40)];
		image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
			[[UIColor tertiarySystemFillColor] setFill];
			[[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 40, 40) cornerRadius:9] fill];
		}];
	});
	return image;
}

void BSLoadRemoteIcon(NSString *urlString, void (^completion)(UIImage *image))
{
	urlString = BSSharpURL(urlString);
	UIImage *cached = BSCachedRemoteIcon(urlString);
	if (cached || urlString.length == 0) {
		dispatch_async(dispatch_get_main_queue(), ^{ completion(cached); });
		return;
	}

	// Aynı simge için birden fazla istek gitmesin.
	static NSMutableDictionary<NSString *, NSMutableArray *> *waiting;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ waiting = [NSMutableDictionary dictionary]; });

	BOOL alreadyLoading = NO;
	@synchronized (waiting) {
		NSMutableArray *list = waiting[urlString];
		alreadyLoading = list != nil;
		if (!list) waiting[urlString] = list = [NSMutableArray array];
		[list addObject:[completion copy]];
	}
	if (alreadyLoading) return;

	NSURL *url = [NSURL URLWithString:urlString];
	void (^finish)(UIImage *) = ^(UIImage *image) {
		if (image) [BSIconCache() setObject:image forKey:urlString];
		NSArray *callbacks;
		@synchronized (waiting) {
			callbacks = waiting[urlString];
			[waiting removeObjectForKey:urlString];
		}
		dispatch_async(dispatch_get_main_queue(), ^{
			for (void (^cb)(UIImage *) in callbacks) cb(image);
		});
	};
	if (!url) { finish(nil); return; }

	[[[NSURLSession sharedSession] dataTaskWithURL:url completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
		UIImage *image = data.length ? [UIImage imageWithData:data] : nil;
		finish(image);
	}] resume];
}

UIImage *BSInstalledAppIcon(NSString *bundleId)
{
	if (bundleId.length == 0) return nil;
	static NSCache *cache;
	static dispatch_once_t once;
	dispatch_once(&once, ^{ cache = [NSCache new]; });
	UIImage *cached = [cache objectForKey:bundleId];
	if (cached) return cached;

	Class proxyClass = NSClassFromString(@"LSApplicationProxy");
	LSApplicationProxy *proxy = [proxyClass respondsToSelector:@selector(applicationProxyForIdentifier:)] ? [proxyClass applicationProxyForIdentifier:bundleId] : nil;
	if (!proxy || !proxy.bundleURL) return nil;   // kurulu değil
	if (![UIImage respondsToSelector:@selector(_applicationIconImageForBundleIdentifier:format:scale:)]) return nil;
	// format 2: ana ekran simgesi (60 pt). 0 (29 pt) listelerde bulanık görünüyordu.
	UIImage *icon = [UIImage _applicationIconImageForBundleIdentifier:bundleId format:2 scale:[UIScreen mainScreen].scale];
	if (!icon) icon = [UIImage _applicationIconImageForBundleIdentifier:bundleId format:0 scale:[UIScreen mainScreen].scale];
	if (icon) [cache setObject:icon forKey:bundleId];
	return icon;
}
