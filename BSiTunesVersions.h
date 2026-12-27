#ifndef BSITUNESVERSIONS_H
#define BSITUNESVERSIONS_H

@import Foundation;

// iTunes'tan canlı sürüm listesi (DENEYSEL).
//
// ipatool'un "list-versions" komutuyla aynı isteği (MZFinance volumeStoreDownloadProduct) gönderir,
// ama kendi girişini yapmaz: istek StoreServices'in SSURLConnectionRequest sınıfıyla cihazın
// App Store servisine (itunesstored) yaptırılır. Hesap anahtarı, kbsync ve cihaz imzası
// gerçek App Store servisi tarafından eklenir; bu yüzden Apple'ın cihaz doğrulamasına takılmaz.
// shouldProcessProtocol kapalıdır: istek indirme başlatmaz, pencere açmaz, sadece cevap okunur.
//
// Cevaptaki softwareVersionExternalIdentifiers = Apple'ın o uygulama için verdiği TÜM sürüm ID'leri.
// Sadece bu Apple ID'nin "sahip olduğu" (daha önce indirdiği / satın aldığı) uygulamalarda çalışır.
//
// Her deneme Documents/BaklavaStore/BaklavaStore-log.txt dosyasına yazılır (sorun bulmak için).

@interface BSiTunesVersions : NSObject

// completion ana thread'de çağrılır.
// versionIds: Apple'ın sürüm ID'leri (bulunamazsa nil)
// latestVersion: en güncel sürümün numarası (ör. "2.4.1"), latestVersionId: onun ID'si
// errorMessage: neden alınamadığı (kullanıcıya kısa açıklama)
+ (void)fetchVersionIdsForAppId:(long long)appId
                     completion:(void (^)(NSArray<NSNumber *> *versionIds,
                                          NSString *latestVersion,
                                          long long latestVersionId,
                                          NSString *errorMessage))completion;

// Bir sürümün bilgilerini iTunes'a sorar: version ("2.4.1"), build ("241"), uploaded (NSDate: paketin
// Apple sunucusuna yüklendiği tarih, Last-Modified), size (bayt). Sonuç cihazda saklanır, bir daha sorulmaz.
// Aynı anda en fazla 2 istek gider; en son istenen önce sorulur. completion ana thread'de.
// info bulunamazsa nil olur ve problem nedenini söyler (kullanıcıya gösterilebilir kısa metin).
// İptal edilen isteklerde ikisi de nil gelir. Ana thread'den çağrılmalıdır.
+ (void)resolveVersionInfo:(long long)versionId appId:(long long)appId
                completion:(void (^)(NSDictionary *info, NSString *problem))completion;

// Bu uygulama için bu oturumda başarısız olan sürüm sorgularını unutur (tekrar denemek için).
+ (void)forgetFailuresForAppId:(long long)appId;

// İndirilmiş bir IPA'nın kendi Info.plist'inden sürüm bilgisini öğrenip saklar
// (sürüm listesinde "bilinmeyen" kalan sürümler için yedek yol). Arka plan thread'inden çağrılabilir.
+ (void)learnInfoFromIPA:(NSString *)path appId:(long long)appId versionId:(long long)versionId;

// Sürümün kod imzasını okur (iOS 15+ "code signature version is no longer supported" kontrolü).
// İmza çalıştırılabilir dosyanın sonunda olduğu için o dosyanın sıkıştırılmış hâli baştan sona indirilir
// (diske yazılmaz). Sonuç sürüm bilgisine kaydedilir: sigChecked, sigModern, sigCDVersion, sigEntitlements, sigDER.
// Aynı anda tek kontrol yapılır. İptal edilirse ikisi de nil gelir. Callback'ler ana thread'de.
+ (void)checkSignatureForAppId:(long long)appId versionId:(long long)versionId
                      progress:(void (^)(long long done, long long total))progress
                    completion:(void (^)(NSDictionary *fields, NSString *problem))completion;
+ (void)cancelSignatureCheck;

// Kod imzası build ve tarihle birlikte otomatik sorulsun mu (varsayılan: evet). Sadece hızlı yollar kullanılır.
+ (BOOL)autoSignatureCheck;
+ (void)setAutoSignatureCheck:(BOOL)enabled;
// Sürüm bilgisi tamam mı (tekrar sorulması gerekmiyor mu)
+ (BOOL)isInfoComplete:(NSDictionary *)info;
+ (BOOL)isCheckingSignature;

// Daha önce bulunmuş sürüm bilgisi (yoksa nil)
+ (NSDictionary *)cachedInfoForAppId:(long long)appId versionId:(long long)versionId;

// Sırada bekleyen (henüz gönderilmemiş) istekleri iptal eder; ör. sürüm ekranı kapanınca.
+ (void)cancelPendingVersionInfo;

// Apple'ın bir sürüm için verdiği indirme kaydı (IPA oluşturmak için): URL, sinfs, metadata, md5.
// versionId 0 ise en güncel sürüm. completion ana thread'de.
+ (void)fetchItemForAppId:(long long)appId versionId:(long long)versionId
               completion:(void (^)(NSDictionary *item, NSString *errorMessage))completion;

// Günlük dosyasının yolu
+ (NSString *)logPath;

// Paylaşmak için günlüğün başına sürüm ve cihaz bilgisi eklenmiş bir kopyasını hazırlar (geçici dosya yolu, hata olursa nil).
+ (NSString *)prepareLogForSharing;

// Günlüğü siler.
+ (void)clearLog;

// Cihazdaki App Store oturumuyla (itunesstored; hesap anahtarı ve çerezlerle) bir istek gönderir.
// Cevap işlenmeden verilir. completion ana thread'de.
+ (void)sendStoreRequest:(NSString *)name
                     URL:(NSURL *)url
                  method:(NSString *)method
                 headers:(NSDictionary<NSString *, NSString *> *)headers
                    body:(NSData *)body
              completion:(void (^)(NSInteger status, NSData *data, NSString *problem))completion;

// Günlüğe bir satır yazar (diğer sınıflar da kullanır: kurulum isteği, IPA indirme).
+ (void)log:(NSString *)format, ... NS_FORMAT_FUNCTION(1, 2);

// Sürüm, sadece yeni bir iOS'un App Store'u gibi istenen listede mi geldi (bu cihazın iOS'u için listelenmiyor)?
+ (BOOL)isNewerOSOnlyVersion:(long long)versionId appId:(long long)appId;

// Cihazın iTunes isteklerinde kullandığı GUID (oturum kimliği).
+ (NSString *)deviceGUID;


@end

#endif /* BSITUNESVERSIONS_H */
