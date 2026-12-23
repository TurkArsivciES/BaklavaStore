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

// App Store'da arama yapar (itunes search, giriş gerektirmez). Cihazın bölgesindeki mağaza kullanılır.
// Her sonuç: appId, bundleId, name, artworkURL, seller, version, paid (BOOL), price (ücretliyse).
// Dönen görev, arama metni değişince iptal edilebilir; iptal edilen aramanın completion'ı çağrılmaz.
+ (NSURLSessionDataTask *)searchAppStore:(NSString *)term
                              completion:(void (^)(NSArray<NSDictionary *> *results, NSString *errorMessage))completion;

// Kullanıcının seçtiği mağaza ülkesi (nil = cihazın bölgesi) ve seçilebilecek ülkeler
+ (NSString *)preferredStoreCountry;
+ (void)setPreferredStoreCountry:(NSString *)country;
+ (NSArray<NSString *> *)selectableStoreCountries;

// Aramada ve uygulama bulmada kullanılan mağaza ülkesi, örn. @"tr"
+ (NSString *)storeCountry;

// Kurulu bir App Store uygulamasının ID'sini cihazdaki iTunesMetadata.plist'ten okur (internet gerekmez).
// Bulamazsa 0 döner.
+ (long long)installedAppIdForBundleId:(NSString *)bundleId;

// Bundle ID'den uygulama bilgisini bulur (searchAppStore sonuçlarıyla aynı biçim).
+ (void)lookupAppForBundleId:(NSString *)bundleId
                  completion:(void (^)(NSDictionary *app, NSString *errorMessage))completion;

// App Store ID'sinden uygulama bilgisini bulur (searchAppStore sonuçlarıyla aynı biçim).
+ (void)lookupAppForAppId:(long long)appId
               completion:(void (^)(NSDictionary *app, NSString *errorMessage))completion;

// Birden çok uygulamanın bilgisini tek seferde bulur (simge, fiyat vb.). Sonuç: appId -> uygulama.
// Bulunamayanlar sonuçta yer almaz; hata olursa boş sözlük döner.
+ (void)lookupAppsForAppIds:(NSArray<NSNumber *> *)appIds
                 completion:(void (^)(NSDictionary<NSNumber *, NSDictionary *> *apps))completion;

// Aynısı, belirli bir ülkenin mağazasında (ör. @"us"). Her sonuçta "country" anahtarı bulunur.
+ (void)lookupAppsForAppIds:(NSArray<NSNumber *> *)appIds
                    country:(NSString *)country
                 completion:(void (^)(NSDictionary<NSNumber *, NSDictionary *> *apps))completion;

// Aynısı; checked: cevap alınan (gerçekten sorulabilen) ID'ler. checked içinde olup sonuçta olmayan
// uygulama o ülkenin App Store'unda yok (kaldırılmış ya da o ülkede satılmıyor) demektir.
+ (void)lookupAppsForAppIds:(NSArray<NSNumber *> *)appIds
                    country:(NSString *)country
          checkedCompletion:(void (^)(NSDictionary<NSNumber *, NSDictionary *> *apps, NSSet<NSNumber *> *checked))completion;

// Uygulamanın tüm sürümlerini iTunes'tan getirir (BSiTunesVersions; cihazın App Store hesabıyla).
// Her öğe: external_identifier (NSNumber); biliniyorsa bundle_version, build, uploaded (NSDate), size.
// Bilinmeyen sürüm bilgileri seçme ekranında satırlar göründükçe sorulur.
// Sadece bu Apple ID'nin sahip olduğu uygulamalarda çalışır. bundleId şu an kullanılmıyor.
+ (void)fetchVersionsForAppId:(long long)appId
                     bundleId:(NSString *)bundleId
                   completion:(void (^)(NSArray<NSDictionary *> *versions, NSString *sourceNote, NSString *errorMessage))completion;

// Aynısı, bundleId olmadan
+ (void)fetchVersionsForAppId:(long long)appId
                   completion:(void (^)(NSArray<NSDictionary *> *versions, NSString *errorMessage))completion;

// Satın alma isteğini itunesstored'a gönderir. versionId 0 ise en güncel sürüm.
// completion ana thread'de çağrılır; errorMessage nil ise istek gönderilmiştir.
+ (void)downloadAppId:(long long)appId
            versionId:(long long)versionId
           completion:(void (^)(NSString *errorMessage))completion;

@end

#endif /* BSSTORE_H */
