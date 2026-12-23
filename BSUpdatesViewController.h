#ifndef BSUPDATESVIEWCONTROLLER_H
#define BSUPDATESVIEWCONTROLLER_H

@import UIKit;

// Güncellemeler ekranı: App Store'da daha yeni sürümü olan kurulu uygulamalar.
// Güncelleme isteği ana ekrana bırakılır (onUpdate), böylece App Store/installd akışı aynı kalır.
@interface BSUpdatesViewController : UITableViewController
- (instancetype)initWithApps:(NSArray<NSDictionary *> *)apps;   // @[@{name, bundleId}]
// Kurulu uygulamalar her yenilemede buradan alınır (sekme olarak açıkken liste değişebilir). Varsa initWithApps'in yerine geçer.
@property (nonatomic, copy) NSArray<NSDictionary *> *(^appsProvider)(void);
@property (nonatomic, copy) void (^onUpdate)(NSDictionary *update);                    // tek uygulama
@property (nonatomic, copy) void (^onUpdateAll)(NSArray<NSDictionary *> *updates);     // yoksayılmayanların hepsi
@property (nonatomic, copy) void (^onChooseVersion)(NSDictionary *update, UIView *sourceView);
@property (nonatomic, copy) void (^onChange)(void);                                      // sayı değişince ana ekran yenilensin
@end

#endif /* BSUPDATESVIEWCONTROLLER_H */
