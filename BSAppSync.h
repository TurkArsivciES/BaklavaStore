#import <Foundation/Foundation.h>

// AppSync Unified (jailbreak tweak'i) durumu. AppSync, installd'nin imza kontrolünü atlatır:
// düzenlenmiş (ör. minimum iOS'u düşürülmüş) IPA'lar böylece kurulabilir.
// Not: Apple'ın eski imzalı (0xe8008029) şifreli App Store dosyaları kurulsa bile açılışta reddedilir.
typedef NS_ENUM(NSInteger, BSAppSyncState) {
	BSAppSyncStateMissing = 0,     // kurulu değil
	BSAppSyncStateInactive,        // dosyalar var ama tweak'ler bu oturumda yüklenmemiş görünüyor
	BSAppSyncStateNeedsRespring,   // yeni kuruldu, SpringBoard yeniden başlatılmamış
	BSAppSyncStateReady,           // kurulu ve kullanılabilir
};

@interface BSAppSync : NSObject

+ (BSAppSyncState)state;
+ (BOOL)isUsable;                  // Ready ya da NeedsRespring (installd kancası respring istemez)
+ (NSString *)version;             // paket yöneticisinin kaydından; bilinmiyorsa nil
+ (NSString *)dylibPath;           // bulunan AppSync dosyası; yoksa nil
+ (BOOL)isRootless;

// Kısa durum metni ("Var · 116.0", "Yok" …) ve açıklaması
+ (NSString *)stateTitle;
+ (NSString *)stateDetail;

// SpringBoard'u yeniden başlatır (önce sbreload, olmazsa SpringBoard'a sinyal). Hata varsa metni döner.
+ (NSString *)respring;

@end
