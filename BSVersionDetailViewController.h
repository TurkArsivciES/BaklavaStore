#ifndef BSVERSIONDETAILVIEWCONTROLLER_H
#define BSVERSIONDETAILVIEWCONTROLLER_H

@import UIKit;

// Bir sürümün bütün bilgileri: özet, uyumluluk, kod imzası, derleme, diller.
// Amaç kullanıcının karar vermek için yeterli bilgiyi görmesi: bilinmeyen alanlar "Bilinmiyor" diye yazılır,
// teknik değerlerin yanında ne anlama geldikleri sade dille açıklanır.
@interface BSVersionDetailViewController : UITableViewController
- (instancetype)initWithVersion:(NSDictionary *)version appInfo:(NSDictionary *)appInfo;
@property (nonatomic, copy) NSDictionary *(^infoProvider)(void);                     // sürümün güncel bilgisi
@property (nonatomic, copy) void (^onChoose)(void);                                   // "Bu sürümü seç"
@property (nonatomic, copy) void (^onCheckSignature)(void (^done)(void));             // kod imzasını kontrol et
@property (nonatomic, copy) void (^onCopyLink)(void);                                 // indirme bağlantısını kopyala
@end

#endif /* BSVERSIONDETAILVIEWCONTROLLER_H */
