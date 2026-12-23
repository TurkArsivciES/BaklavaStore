#ifndef BSAPPSTOREHISTORY_H
#define BSAPPSTOREHISTORY_H

@import Foundation;

// App Store'daki sürüm geçmişi (sürüm, tarih, yenilikler notu).
// Kaynak: uygulamanın apps.apple.com sayfası (Apple). Sayfadaki gömülü verilerden okunur; giriş gerekmez.
// Apple'ın sayfası bütün sürümleri değil, Apple'ın gösterdiği geçmişi verir.
//
// Her öğe: version (NSString), date (NSDate, biliniyorsa), notes (NSString, boş olabilir)
// En yeni üstte. completion ana thread'de.

@interface BSAppStoreHistory : NSObject
+ (void)fetchHistoryForAppId:(long long)appId completion:(void (^)(NSArray<NSDictionary *> *entries, NSString *errorMessage))completion;
// Önbellekte varsa hemen (yoksa nil)
+ (NSArray<NSDictionary *> *)cachedHistoryForAppId:(long long)appId;
// "1.2.0" ile "1.2" aynı sürüm sayılır
+ (BOOL)version:(NSString *)a matches:(NSString *)b;
@end

#endif /* BSAPPSTOREHISTORY_H */
