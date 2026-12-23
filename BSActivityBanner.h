#ifndef BSACTIVITYBANNER_H
#define BSACTIVITYBANNER_H

@import UIKit;

// Ekranın üstünde duran, ekranı kapatmayan ilerleme kartları (IPA indirme, App Store kurulumu).
// Kartlar ayrı, dokunuşları geçiren bir pencerede durur: altındaki ekran kullanılmaya devam eder.
// Tüm metodlar ana thread'den çağrılmalı.

@interface BSActivityBanner : NSObject

// Kart yoksa oluşturur, varsa günceller. fraction < 0: belirsiz (dönen gösterge).
// cancel: X'e basınca çağrılır (nil ise X kartı sadece kapatır).
// tap: karta dokununca çağrılır (nil olabilir).
+ (void)showItem:(NSString *)identifier
           title:(NSString *)title
          detail:(NSString *)detail
        fraction:(double)fraction
            icon:(UIImage *)icon
          cancel:(void (^)(void))cancel
             tap:(void (^)(void))tap;

// Sadece metin ve ilerlemeyi günceller (kart yoksa bir şey yapmaz).
+ (void)updateItem:(NSString *)identifier detail:(NSString *)detail fraction:(double)fraction;

// Kartı biten durumuna geçirir (yeşil/kırmızı simge) ve delay saniye sonra kaldırır (0: hemen).
+ (void)finishItem:(NSString *)identifier success:(BOOL)success detail:(NSString *)detail removeAfter:(NSTimeInterval)delay tap:(void (^)(void))tap;

+ (void)removeItem:(NSString *)identifier;
+ (BOOL)hasItem:(NSString *)identifier;

@end

#endif /* BSACTIVITYBANNER_H */
