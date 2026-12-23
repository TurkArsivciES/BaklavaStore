#import <Foundation/Foundation.h>

// Kurulu uygulamaları yönetme: aç, verileri temizle, kaydedilmiş IPA'ları sil, uygulamayı sil.
@interface BSAppManager : NSObject

// Uygulamayı açar. Açılamazsa NO.
+ (BOOL)openBundleId:(NSString *)bundleId;

// Uygulamanın veri klasörünü (Documents, Library, tmp) boşaltır; klasör yapısı yeniden oluşturulur.
// completion ana thread'de; errorMessage nil ise başarılı.
+ (void)clearDataForBundleId:(NSString *)bundleId completion:(void (^)(NSString *errorMessage))completion;

// IPA Kütüphanesi'nde bu uygulamaya ait kaç IPA var / hepsini sil (silinen sayısı döner)
+ (NSUInteger)cachedIPACountForBundleId:(NSString *)bundleId;
+ (NSUInteger)deleteCachedIPAsForBundleId:(NSString *)bundleId;

// Uygulamayı siler (verileriyle birlikte). completion ana thread'de.
+ (void)uninstallBundleId:(NSString *)bundleId completion:(void (^)(NSString *errorMessage))completion;

@end
