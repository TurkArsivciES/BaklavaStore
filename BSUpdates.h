#import <Foundation/Foundation.h>

// Güncellemeleri takip etme: kurulu App Store uygulamalarının sürümü, App Store'daki en yeni sürümle karşılaştırılır.
// Bilgiler sadece Apple'dan gelir (cihaz + iTunes arama servisi). Güncelleme engellenmez; sadece gösterilir.

@interface BSUpdates : NSObject

// apps: @[@{name, bundleId}] (kurulu uygulamalar)
// completion ana thread'de: her öğe @{appId, bundleId, name, installed, latest, artworkURL, ignored,
//                                    versionDate (ISO metin), releaseNotes (biliniyorsa)}
+ (void)checkApps:(NSArray<NSDictionary *> *)apps completion:(void (^)(NSArray<NSDictionary *> *updates, NSString *errorMessage))completion;

// Güncelleme sayısı değişince (her kontrolden sonra) gönderilir; sekme rozeti bunu dinler.
extern NSString *const BSUpdatesDidChangeNotification;

// Son kontrolde bulunan (yoksayılmayan) güncelleme sayısı; hiç kontrol edilmediyse -1
+ (NSInteger)lastCount;

// "Yoksay": bu uygulama için güncelleme gösterilmez ve "Tümünü güncelle" onu atlar.
+ (BOOL)isIgnored:(NSString *)bundleId;
+ (void)setIgnored:(BOOL)ignored bundleId:(NSString *)bundleId;

// "3.0.6" < "3.1.2" gibi karşılaştırma (sadece sayısal parçalar)
+ (NSComparisonResult)compareVersion:(NSString *)a to:(NSString *)b;

@end
