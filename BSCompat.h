#import <Foundation/Foundation.h>

// Bir sürümün bu cihazla uyumluluğu.
// Bilgiler sürümün kendi IPA'sından gelir: Info.plist (MinimumOSVersion, UIDeviceFamily,
// UIRequiredDeviceCapabilities), ana çalıştırılabilir dosyanın Mach-O başlığı (32/64-bit) ve
// okunduysa kod imzası (iOS 15+: CodeDirectory >= 0x20400, yetkiler varsa DER kopyası).

typedef NS_ENUM(NSInteger, BSCompatLevel) {
	BSCompatUnknown = 0,   // bilgi yok (henüz okunmadı ya da okunamadı)
	BSCompatOK,            // bu cihazda çalışır
	BSCompatWarning,       // çalışabilir ama bir not var (ör. iPad'de iPhone uygulaması)
	BSCompatNo,            // bu cihazda çalışmaz (daha yeni iOS gerekli, 32-bit, sadece iPad)
};

@interface BSCompat : NSObject


// Info.plist'ten uyumluluk alanlarını çıkarır: minOS, families, requires64, compatChecked.
+ (NSDictionary *)fieldsFromInfoPlist:(NSDictionary *)plist;

// Çalıştırılabilir dosyanın başından (en az birkaç KB) mimarileri çıkarır: archs (BSArch* bayrakları).
// Anlaşılamazsa boş sözlük döner.
+ (NSDictionary *)fieldsFromExecutablePrefix:(const uint8_t *)bytes length:(size_t)length;

// Sürüm bilgisine (yukarıdaki alanlar) göre bu cihazla uyumluluk.
// summary: satırda gösterilecek kısa metin; reasons: uyarıda gösterilecek açıklamalar.
+ (BSCompatLevel)evaluate:(NSDictionary *)info summary:(NSString **)summary reasons:(NSArray<NSString *> **)reasons;

// Bu cihazın iOS sürümü (ör. "17.3.1")
+ (NSString *)deviceOSVersion;

@end
