#ifndef BSLOCALIZATION_H
#define BSLOCALIZATION_H

@import Foundation;

// Çok dil desteği.
// Koddaki metinler İngilizcedir ve anahtar olarak kullanılır: BSL(@"Cancel").
// Diğer diller uygulama paketindeki "Localizable-<dil>.strings" dosyalarından okunur,
// örn. Localizable-tr.strings. Yeni bir dil eklemek için bu dosyayı kopyalayıp çevirmek yeterli.
// Çevirisi olmayan metin İngilizce gösterilir.

// Metnin seçili dildeki karşılığı
NSString *BSL(NSString *key);

// Biçimli metin: BSLF(@"%@ backed up", name)
#define BSLF(key, ...) [NSString stringWithFormat:BSL(key), __VA_ARGS__]

// Dil değişince gönderilen bildirim (arayüz yeniden kurulur)
extern NSString *const BSLanguageDidChangeNotification;

@interface BSLocalization : NSObject

// Şu an kullanılan dil kodu, örn. @"tr" ya da @"en"
+ (NSString *)currentLanguage;

// Kullanıcının seçtiği dil; nil ise cihazın diline göre otomatik
+ (NSString *)preferredLanguage;
+ (void)setPreferredLanguage:(NSString *)language;

// Uygulamada bulunan diller (her zaman "en" dahil)
+ (NSArray<NSString *> *)availableLanguages;

// Dilin kendi dilindeki adı, örn. @"tr" -> @"Türkçe"
+ (NSString *)displayNameForLanguage:(NSString *)language;

@end

// Tarihler her yerde gün-ay-yıl biçiminde gösterilir: "23-12-2026".
// Apple'ın sürüm tarihleri UTC'dir (yerel saatle gece yüklenen sürüm bir gün kayardı); dosya/yedek tarihleri yerel saat.
NSString *BSDateText(NSDate *date);                       // UTC, "1 Ocak 2000"
NSString *BSLocalDateText(NSDate *date, BOOL withTime);   // yerel saat, "1 Ocak 2000" (+ " 14:30")
NSString *BSDateTimeText(NSDate *date);                   // yerel saat, "1 Ocak 2000 01:22:47" (sürüm listesi)

#endif /* BSLOCALIZATION_H */
