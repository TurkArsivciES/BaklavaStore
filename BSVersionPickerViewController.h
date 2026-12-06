#ifndef BSVERSIONPICKERVIEWCONTROLLER_H
#define BSVERSIONPICKERVIEWCONTROLLER_H

@import UIKit;

typedef void (^BSVersionPickerCompletion)(NSDictionary *selectedVersion);

@interface BSVersionPickerViewController : UITableViewController
- (instancetype)initWithVersions:(NSArray<NSDictionary *> *)versions completion:(BSVersionPickerCompletion)completion;
@end

#endif /* BSVERSIONPICKERVIEWCONTROLLER_H */
