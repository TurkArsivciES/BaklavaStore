#import "BSFavorites.h"

NSString *const BSFavoritesDidChangeNotification = @"BSFavoritesDidChangeNotification";

static NSString *const kBSFavoriteAppsKey = @"BSFavoriteApps";
static NSString *const kBSFavoriteVersionsKey = @"BSFavoriteVersions";

static long long BSLong(id value)
{
	if ([value respondsToSelector:@selector(longLongValue)]) return [value longLongValue];
	return 0;
}

// Sadece plist'e yazılabilen değerleri bırakır (NSNull vb. NSUserDefaults'u çökertir).
static NSDictionary *BSClean(NSDictionary *input)
{
	NSMutableDictionary *out = [NSMutableDictionary dictionary];
	[input enumerateKeysAndObjectsUsingBlock:^(id key, id obj, BOOL *stop) {
		if (![key isKindOfClass:[NSString class]]) return;
		if ([key isEqualToString:@"appDescription"]) return;   // uzun açıklama ayarlara yazılmaz
		if ([obj isKindOfClass:[NSString class]] || [obj isKindOfClass:[NSNumber class]] || [obj isKindOfClass:[NSDate class]])
			out[key] = obj;
	}];
	return out;
}

@implementation BSFavorites

+ (NSArray<NSDictionary *> *)arrayForKey:(NSString *)key
{
	NSArray *array = [[NSUserDefaults standardUserDefaults] arrayForKey:key];
	NSMutableArray *valid = [NSMutableArray array];
	for (id item in array) if ([item isKindOfClass:[NSDictionary class]]) [valid addObject:item];
	return valid;
}

+ (void)saveArray:(NSArray *)array forKey:(NSString *)key
{
	[[NSUserDefaults standardUserDefaults] setObject:array forKey:key];
	dispatch_async(dispatch_get_main_queue(), ^{
		[[NSNotificationCenter defaultCenter] postNotificationName:BSFavoritesDidChangeNotification object:nil];
	});
}

#pragma mark - Uygulamalar

+ (NSArray<NSDictionary *> *)favoriteApps
{
	return [self arrayForKey:kBSFavoriteAppsKey];
}

+ (BOOL)isFavoriteApp:(NSString *)bundleId
{
	if (bundleId.length == 0) return NO;
	for (NSDictionary *app in [self favoriteApps])
		if ([app[@"bundleId"] isEqual:bundleId]) return YES;
	return NO;
}

+ (void)addFavoriteApp:(NSDictionary *)app
{
	NSString *bundleId = app[@"bundleId"];
	if (![bundleId isKindOfClass:[NSString class]] || bundleId.length == 0) return;
	NSMutableArray *list = [[self favoriteApps] mutableCopy];
	for (NSDictionary *existing in list) if ([existing[@"bundleId"] isEqual:bundleId]) return;
	NSMutableDictionary *entry = [BSClean(app) mutableCopy];
	entry[@"added"] = [NSDate date];
	[list insertObject:entry atIndex:0];
	[self saveArray:list forKey:kBSFavoriteAppsKey];
}

+ (void)removeFavoriteApp:(NSString *)bundleId
{
	NSMutableArray *list = [[self favoriteApps] mutableCopy];
	NSUInteger before = list.count;
	[list filterUsingPredicate:[NSPredicate predicateWithFormat:@"bundleId != %@", bundleId]];
	if (list.count != before) [self saveArray:list forKey:kBSFavoriteAppsKey];
}

+ (void)updateFavoriteApp:(NSString *)bundleId withInfo:(NSDictionary *)info
{
	NSMutableArray *list = [[self favoriteApps] mutableCopy];
	for (NSUInteger i = 0; i < list.count; i++) {
		if (![list[i][@"bundleId"] isEqual:bundleId]) continue;
		NSMutableDictionary *entry = [list[i] mutableCopy];
		[entry addEntriesFromDictionary:BSClean(info)];
		entry[@"bundleId"] = bundleId;
		if ([entry isEqualToDictionary:list[i]]) return;
		list[i] = entry;
		[self saveArray:list forKey:kBSFavoriteAppsKey];
		return;
	}
}

#pragma mark - Sürümler

+ (NSArray<NSDictionary *> *)favoriteVersions
{
	return [self arrayForKey:kBSFavoriteVersionsKey];
}

+ (NSArray<NSDictionary *> *)favoriteVersionsForAppId:(long long)appId
{
	NSMutableArray *result = [NSMutableArray array];
	for (NSDictionary *v in [self favoriteVersions])
		if (BSLong(v[@"appId"]) == appId) [result addObject:v];
	return result;
}

+ (BOOL)isFavoriteVersion:(long long)versionId appId:(long long)appId
{
	for (NSDictionary *v in [self favoriteVersions])
		if (BSLong(v[@"appId"]) == appId && BSLong(v[@"versionId"]) == versionId) return YES;
	return NO;
}

+ (void)addFavoriteVersion:(NSDictionary *)version
{
	long long appId = BSLong(version[@"appId"]);
	long long versionId = BSLong(version[@"versionId"]);
	if (appId <= 0 || versionId <= 0) return;
	if ([self isFavoriteVersion:versionId appId:appId]) return;
	NSMutableDictionary *entry = [BSClean(version) mutableCopy];
	entry[@"appId"] = @(appId);
	entry[@"versionId"] = @(versionId);
	entry[@"added"] = [NSDate date];
	NSMutableArray *list = [[self favoriteVersions] mutableCopy];
	[list insertObject:entry atIndex:0];
	[self saveArray:list forKey:kBSFavoriteVersionsKey];
}

+ (void)removeFavoriteVersion:(long long)versionId appId:(long long)appId
{
	NSMutableArray *list = [NSMutableArray array];
	BOOL changed = NO;
	for (NSDictionary *v in [self favoriteVersions]) {
		if (BSLong(v[@"appId"]) == appId && BSLong(v[@"versionId"]) == versionId) { changed = YES; continue; }
		[list addObject:v];
	}
	if (changed) [self saveArray:list forKey:kBSFavoriteVersionsKey];
}

@end
