#import <Foundation/Foundation.h>

// IPA'yı installd ile doğrudan kurar (App Store'u ve ödeme penceresini atlar).
// IPA'nın içindeki lisans (SC_Info/*.sinf) ve iTunesMetadata.plist korunur: uygulama bu Apple ID ile açılır.
// Gerekli yetki: com.apple.private.mobileinstall.allowedSPI
typedef NS_ENUM(NSInteger, BSInstallMethod) {
	BSInstallMethodAsk = -1,       // her seferinde sor (varsayılan)
	BSInstallMethodAppStore = 0,   // App Store isteği (itunesstored indirir, installd kurar)
	BSInstallMethodInstalld,       // IPA indir + installd
	BSInstallMethodAppSync,        // IPA indir + installd, imza kontrolünü AppSync Unified atlatır (jailbreak)
};

@interface BSInstaller : NSObject

// Ayarlar → Kurulum → Varsayılan yöntem
+ (BSInstallMethod)defaultMethod;
+ (void)setDefaultMethod:(BSInstallMethod)method;
+ (NSString *)titleForMethod:(BSInstallMethod)method;

// Ayarlar → Kurulum → Eski sürüme geçerken önce yedekle (varsayılan açık)
+ (BOOL)safeDowngrade;
+ (void)setSafeDowngrade:(BOOL)on;

// Kurulum hatası "installd eski sürümü yenisinin üstüne kurmadı" mı?
+ (BOOL)isDowngradeRefusal:(NSString *)errorMessage;

// status ve completion ana thread'de çağrılır. errorMessage nil ise kurulum başarılı.
+ (void)installIPAAtPath:(NSString *)path
                bundleId:(NSString *)bundleId
                  status:(void (^)(NSString *status))status
              completion:(void (^)(NSString *errorMessage))completion;

@end
