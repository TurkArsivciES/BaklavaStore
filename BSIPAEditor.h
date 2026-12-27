#import <Foundation/Foundation.h>

// Kütüphane'deki bir IPA'nın Info.plist'ini düzenler. Orijinal IPA'ya dokunulmaz: değişiklikler bir kopyaya
// yazılır ("<ad>-edited.ipa"). Kopyanın imzası artık Info.plist'le uyuşmadığı için sadece AppSync Unified ile kurulur.
// Yapılan değişiklikler kopyanın Info.plist'inde "BaklavaStoreEdits" altında saklanır (eski → yeni).
// Düzenlenebilen alanlar
extern NSString *const BSEditKeyMinimumOS;        // MinimumOSVersion (metin)
extern NSString *const BSEditKeyDeviceFamily;     // UIDeviceFamily (NSArray<NSNumber *>: 1 iPhone, 2 iPad)
extern NSString *const BSEditKeyCapabilities;     // UIRequiredDeviceCapabilities (dizi ya da sözlük, olduğu biçimde)
extern NSString *const BSEditKeyDisplayName;      // CFBundleDisplayName

@interface BSIPAEditor : NSObject

// IPA'daki Info.plist (Payload/<Ad>.app/Info.plist); okunamazsa nil
+ (NSDictionary *)infoPlistOfIPA:(NSString *)path;

// Değişiklikleri bir kopyaya yazar. changes: anahtar → yeni değer (NSNull: alanı sil).
// Başarılıysa yeni IPA'nın yolunu döner; olmazsa nil ve errorMessage.
+ (NSString *)saveEditedCopyOf:(NSString *)path changes:(NSDictionary *)changes errorMessage:(NSString **)errorMessage;

// Bu IPA BaklavaStore'da düzenlenmiş mi; düzenlendiyse "Alan: eski → yeni" satırları
+ (NSArray<NSString *> *)editSummaryOfIPA:(NSString *)path;

// Cihazın iOS sürümü ("17.3.1") ve sürüm karşılaştırma (a, b'den yeni mi)
+ (NSString *)deviceOSVersion;
+ (BOOL)version:(NSString *)a isNewerThan:(NSString *)b;

// Asıl dosya bu cihazın iOS'undan yeni bir iOS için derlendiyse uyarı metni; değilse nil
+ (NSString *)binaryWarningForMinimum:(NSString *)binaryMinimumOS;

// Bir değeri ekranda göstermek için kısa metin
+ (NSString *)describeValue:(id)value forKey:(NSString *)key;

@end
