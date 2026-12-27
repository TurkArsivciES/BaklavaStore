#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

// Kütüphane'deki bir IPA'nın Info.plist'ini düzenler (minimum iOS, cihaz ailesi, gereken donanım, ana ekran adı).
// Değişiklikler bir kopyaya yazılır; kopya sadece AppSync Unified ile kurulabilir.
@interface BSIPAEditViewController : UITableViewController
- (instancetype)initWithIPAPath:(NSString *)path;
@property (nonatomic, copy, nullable) void (^onSaved)(NSString *newPath);
@end

NS_ASSUME_NONNULL_END
