#import "BSUpdates.h"
#import "BSStore.h"
#import "BSBackup.h"
#import "BSLocalization.h"

static NSString *const kBSIgnoredUpdatesKey = @"BSIgnoredUpdates";
static NSInteger BSLastUpdateCount = -1;
NSString *const BSUpdatesDidChangeNotification = @"BSUpdatesDidChange";

@implementation BSUpdates

+ (NSInteger)lastCount
{
	return BSLastUpdateCount;
}

+ (BOOL)isIgnored:(NSString *)bundleId
{
	if (!bundleId.length) return NO;
	return [[[NSUserDefaults standardUserDefaults] arrayForKey:kBSIgnoredUpdatesKey] containsObject:bundleId];
}

+ (void)setIgnored:(BOOL)ignored bundleId:(NSString *)bundleId
{
	if (!bundleId.length) return;
	NSMutableArray *list = [[[NSUserDefaults standardUserDefaults] arrayForKey:kBSIgnoredUpdatesKey] mutableCopy] ?: [NSMutableArray array];
	[list removeObject:bundleId];
	if (ignored) [list addObject:bundleId];
	[[NSUserDefaults standardUserDefaults] setObject:list forKey:kBSIgnoredUpdatesKey];
}

+ (NSComparisonResult)compareVersion:(NSString *)a to:(NSString *)b
{
	NSCharacterSet *separators = [NSCharacterSet characterSetWithCharactersInString:@".-_ "];
	NSArray *pa = [a componentsSeparatedByCharactersInSet:separators], *pb = [b componentsSeparatedByCharactersInSet:separators];
	NSUInteger n = MAX(pa.count, pb.count);
	for (NSUInteger i = 0; i < n; i++) {
		long long x = i < pa.count ? [pa[i] longLongValue] : 0, y = i < pb.count ? [pb[i] longLongValue] : 0;
		if (x < y) return NSOrderedAscending;
		if (x > y) return NSOrderedDescending;
	}
	return NSOrderedSame;
}

+ (void)checkApps:(NSArray<NSDictionary *> *)apps completion:(void (^)(NSArray<NSDictionary *> *, NSString *))completion
{
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		// Sadece App Store'dan gelen uygulamalar (iTunesMetadata'sında App Store ID'si olanlar)
		NSMutableDictionary<NSNumber *, NSDictionary *> *installed = [NSMutableDictionary dictionary];
		for (NSDictionary *app in apps) {
			NSString *bundleId = app[@"bundleId"];
			long long appId = [BSStore installedAppIdForBundleId:bundleId];
			NSString *version = [BSBackup installedVersionForBundleId:bundleId];
			if (appId <= 0 || !version.length) continue;
			installed[@(appId)] = @{@"bundleId": bundleId, @"name": app[@"name"] ?: bundleId, @"installed": version};
		}
		if (!installed.count) {
			dispatch_async(dispatch_get_main_queue(), ^{
				BSLastUpdateCount = 0;
				[[NSNotificationCenter defaultCenter] postNotificationName:BSUpdatesDidChangeNotification object:nil];
				completion(@[], nil);
			});
			return;
		}
		dispatch_async(dispatch_get_main_queue(), ^{
			[BSStore lookupAppsForAppIds:installed.allKeys completion:^(NSDictionary<NSNumber *, NSDictionary *> *found) {
				NSMutableArray *updates = [NSMutableArray array];
				for (NSNumber *appId in installed) {
					NSDictionary *local = installed[appId], *store = found[appId];
					NSString *latest = store[@"version"];
					if (!latest.length || [self compareVersion:local[@"installed"] to:latest] != NSOrderedAscending) continue;
					NSMutableDictionary *u = [local mutableCopy];
					u[@"appId"] = appId;
					u[@"latest"] = latest;
					if (store[@"artworkURL"]) u[@"artworkURL"] = store[@"artworkURL"];
					// Son sürümün tarihi ve yenilikler notu (Apple'ın arama servisinden)
					if (store[@"versionDate"]) u[@"versionDate"] = store[@"versionDate"];
					if (store[@"releaseNotes"]) u[@"releaseNotes"] = store[@"releaseNotes"];
					u[@"ignored"] = @([self isIgnored:local[@"bundleId"]]);
					[updates addObject:u];
				}
				[updates sortUsingComparator:^NSComparisonResult(NSDictionary *x, NSDictionary *y) {
					return [x[@"name"] localizedCaseInsensitiveCompare:y[@"name"]];
				}];
				BSLastUpdateCount = [updates filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"ignored == NO"]].count;
				[[NSNotificationCenter defaultCenter] postNotificationName:BSUpdatesDidChangeNotification object:nil];
				completion(updates, found.count ? nil : BSL(@"The App Store couldn't be reached."));
			}];
		});
	});
}

@end
