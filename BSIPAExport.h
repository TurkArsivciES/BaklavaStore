#ifndef BSIPAEXPORT_H
#define BSIPAEXPORT_H

@import Foundation;

// Kurulu bir uygulamayı .ipa olarak dışa aktarır. Apple sunucularıyla hiç iletişim kurmaz;
// cihazdaki .app paketi Payload/ klasörüne konup zip'lenir, yanına iTunesMetadata.plist eklenir.
// IPA'lar /var/mobile/Documents/BaklavaStore/IPAs altına kaydedilir (Filza ile görülebilir).
//
// Not: App Store uygulamaları FairPlay ile şifrelidir. Dışa aktarılan IPA da şifreli kalır
// ve sadece uygulamayı indiren Apple ID ile giriş yapılmış cihazlarda çalışır.

typedef NS_ENUM(NSInteger, BSEncryptionState) {
	BSEncryptionUnknown = -1,
	BSEncryptionNone = 0,
	BSEncryptionFairPlay = 1,
};

@interface BSIPAExport : NSObject

// IPA'ların kaydedildiği klasör
+ (NSString *)exportsDirectory;

// Uygulamanın ana dosyası şifreli mi?
+ (BSEncryptionState)encryptionStateOfExecutable:(NSString *)path;

// Dışa aktarır. progress ve completion ana thread'de çağrılır; hata yoksa errorMessage nil.
// stripPersonalInfo: iTunesMetadata.plist içindeki Apple ID e-postası, ad ve hesap bilgileri silinir.
+ (void)exportBundleId:(NSString *)bundleId
     stripPersonalInfo:(BOOL)stripPersonalInfo
              progress:(void (^)(double fraction))progress
            completion:(void (^)(NSURL *ipaURL, unsigned long long size, BSEncryptionState encryption, NSString *errorMessage))completion;

@end

#endif /* BSIPAEXPORT_H */
