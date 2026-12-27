#ifndef BSACCOUNT_H
#define BSACCOUNT_H

@import Foundation;

// Cihazda App Store'a giriş yapmış hesabı OKUR (giriş yaptırmaz, şifre istemez).
// Birden fazla kaynak denenir çünkü tek bir API her iOS sürümünde çalışmıyor:
//  - Accounts framework (yeni iOS: AppleAccount / iTunesStore)
//  - StoreServices / SSAccountStore (eski iOS)
typedef NS_ENUM(NSInteger, BSAccountState) {
	BSAccountStateUnknown = 0,   // okunamadı — cihaz yine de giriş yapmış olabilir
	BSAccountStateSignedIn,      // en az bir bilgi okundu
};

@interface BSAccount : NSObject

+ (BSAccountState)state;
+ (BOOL)isSignedIn;             // state == SignedIn (geriye dönük kolaylık)
+ (NSString *)appleId;          // "ornek@icloud.com" (okunamazsa nil)
+ (NSString *)maskedAppleId;    // "o•••@icloud.com" (ekran görüntülerinde e-posta görünmesin)
+ (NSString *)displayName;      // "Ad Soyad" (yoksa nil)
+ (NSString *)storefrontId;     // "143480" (hesabın mağazası; okunamazsa nil)
+ (NSString *)countryCode;      // "tr" (bilinen mağazalar için; yoksa nil)
+ (NSString *)storefrontCountryCode;  // "TUR" (SKStorefront'tan 3 harfli; yedek gösterim)
+ (NSString *)deviceGUID;       // cihazın iTunes GUID'i (oturum kimliği)

@end

#endif /* BSACCOUNT_H */
