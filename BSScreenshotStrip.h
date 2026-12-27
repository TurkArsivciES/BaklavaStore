#ifndef BSSCREENSHOTSTRIP_H
#define BSSCREENSHOTSTRIP_H

@import UIKit;

// Uygulama sayfasındaki App Store ekran görüntüleri: yatay kaydırılan şerit.
// iPhone ve iPad görüntüleri varsa üstte seçici çıkar. Dokununca tam ekran açılır.
@interface BSScreenshotStrip : UIView
@property (nonatomic, copy) void (^onTap)(NSArray<NSString *> *urls, NSUInteger index);
- (void)setPhoneURLs:(NSArray<NSString *> *)phone padURLs:(NSArray<NSString *> *)pad;
@end

// Tam ekran görüntüleyici: sağa sola kaydırılır, dokununca kapanır.
@interface BSScreenshotViewer : UIViewController
- (instancetype)initWithURLs:(NSArray<NSString *> *)urls index:(NSUInteger)index;
@end

#endif /* BSSCREENSHOTSTRIP_H */
