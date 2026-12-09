#ifndef BSBACKUPSVIEWCONTROLLER_H
#define BSBACKUPSVIEWCONTROLLER_H

@import UIKit;

// Yedekler ekranı. bundleId verilirse sadece o uygulamanın yedekleri gösterilir.
@interface BSBackupsViewController : UITableViewController
- (instancetype)initWithBundleId:(NSString *)bundleId;
@end

#endif /* BSBACKUPSVIEWCONTROLLER_H */
