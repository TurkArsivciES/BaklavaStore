#ifndef BSAPPPAGEVIEWCONTROLLER_H
#define BSAPPPAGEVIEWCONTROLLER_H

@import UIKit;
@class BSRootViewController;

// Uygulama sayfası (App Store'daki ürün sayfası gibi): simge, ad, geliştirici, AÇ/İNDİR, puan · yaş · kategori · boyut,
// sürümler, uygulama işlemleri, yenilikler ve bilgiler. Bilgiler sadece Apple'dan (cihaz + iTunes arama servisi).
// İndirme, kurulum ve yönetim işlemleri Uygulamalar ekranındaki akışlarla yapılır (host).
@interface BSAppPageViewController : UITableViewController
- (instancetype)initWithApp:(NSDictionary *)app host:(BSRootViewController *)host;
@end

#endif /* BSAPPPAGEVIEWCONTROLLER_H */
