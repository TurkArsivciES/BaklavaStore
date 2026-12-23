#ifndef BSROOTVIEWCONTROLLER_H
#define BSROOTVIEWCONTROLLER_H

@import UIKit;

// Uygulamalar sekmesi: kurulu uygulamalar, favoriler, App Store araması, link ile indirme.
// İndirme ve kurulum akışları da burada; diğer sekmeler (Güncellemeler) bunları kullanır.
@interface BSRootViewController : UITableViewController
@property (nonatomic, copy, readonly) NSArray<NSDictionary *> *apps;   // kurulu uygulamalar: @{name, bundleId}
- (void)startDownloadForApp:(NSDictionary *)app versionId:(long long)versionId label:(NSString *)label;
- (void)updateAll:(NSArray<NSDictionary *> *)updates;
- (void)lookupAndChooseVersionForApp:(NSDictionary *)app fromView:(UIView *)view;
// Uygulama sayfasının kullandığı işlemler
- (void)showVersionListForApp:(NSDictionary *)app;
- (void)chooseActionForApp:(NSDictionary *)app versionId:(long long)versionId version:(NSString *)version;
- (void)backupApp:(NSDictionary *)app;
- (void)chooseIPAExportForApp:(NSDictionary *)app fromView:(UIView *)view;
- (void)toggleFavoriteApp:(NSDictionary *)app;
- (void)confirmClearDataForApp:(NSDictionary *)app;
- (void)confirmDeleteCachedIPAsForApp:(NSDictionary *)app count:(NSUInteger)count;
- (void)confirmUninstallApp:(NSDictionary *)app;
@end

#endif /* BSROOTVIEWCONTROLLER_H */
