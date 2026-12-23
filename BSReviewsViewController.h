#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// Değerlendirmeler ve yorumlar: istenen ülkenin App Store'undaki puan ve yorumlar; "Yorum yaz" App Store'u açar.
@interface BSReviewsViewController : UITableViewController
- (instancetype)initWithApp:(NSDictionary *)app;
@end

NS_ASSUME_NONNULL_END
