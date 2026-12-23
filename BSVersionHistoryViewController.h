#ifndef BSVERSIONHISTORYVIEWCONTROLLER_H
#define BSVERSIONHISTORYVIEWCONTROLLER_H

@import UIKit;
@class BSRootViewController;

// Sürüm geçmişi: App Store'daki geçmiş (tarih + yenilikler notu) ile Apple sunucusundaki sürümler (tarih + sürüm ID)
// tek listede. Sunucuda bulunan sürümler buradan indirilebilir.
@interface BSVersionHistoryViewController : UITableViewController
- (instancetype)initWithApp:(NSDictionary *)app host:(BSRootViewController *)host;
@end

#endif /* BSVERSIONHISTORYVIEWCONTROLLER_H */
