#import <Foundation/Foundation.h>

// IPA'yı installd ile doğrudan kurar (App Store'u ve ödeme penceresini atlar).
// IPA'nın içindeki lisans (SC_Info/*.sinf) ve iTunesMetadata.plist korunur: uygulama bu Apple ID ile açılır.
// Gerekli yetki: com.apple.private.mobileinstall.allowedSPI
@interface BSInstaller : NSObject

// status ve completion ana thread'de çağrılır. errorMessage nil ise kurulum başarılı.
+ (void)installIPAAtPath:(NSString *)path
                bundleId:(NSString *)bundleId
                  status:(void (^)(NSString *status))status
              completion:(void (^)(NSString *errorMessage))completion;

@end
