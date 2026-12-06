#ifndef BSSTORE_H
#define BSSTORE_H

@import Foundation;

// App Store ile konuşan her şey burada: uygulama arama, sürüm listesi, indirme.
@interface BSStore : NSObject

// App Store linkinden uygulama ID'sini çıkarır. Bulamazsa 0 döner.
// Örnek: https://apps.apple.com/tr/app/idle-miner/id1116645064?l=tr -> 1116645064
+ (long long)appIdFromLink:(NSString *)link;

// Bundle ID'den App Store uygulama ID'sini bulur (itunes lookup).
+ (void)lookupAppIdForBundleId:(NSString *)bundleId
                    completion:(void (^)(long long appId, NSString *errorMessage))completion;

// Sunucudan eski sürüm listesini getirir. Her öğe: bundle_version, external_identifier.
+ (void)fetchVersionsForAppId:(long long)appId
                   completion:(void (^)(NSArray<NSDictionary *> *versions, NSString *errorMessage))completion;

// Satın alma isteğini itunesstored'a gönderir. versionId 0 ise en güncel sürüm.
// completion ana thread'de çağrılır; errorMessage nil ise istek gönderilmiştir.
+ (void)downloadAppId:(long long)appId
            versionId:(long long)versionId
           completion:(void (^)(NSString *errorMessage))completion;

@end

#endif /* BSSTORE_H */
