#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// BaklavaStore içinde yıldız ve yorum yazma (cihazdaki Apple ID ile; App Store açılmaz).
// Bir UINavigationController içinde modal olarak gösterilir: [BSWriteReviewViewController presentForApp:from:]
@interface BSWriteReviewViewController : UIViewController
+ (void)presentForApp:(NSDictionary *)app from:(UIViewController *)presenter;
@property (nonatomic, copy, nullable) void (^onSent)(void);
@end

NS_ASSUME_NONNULL_END
