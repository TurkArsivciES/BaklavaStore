@import UIKit;

// Bir sürümün Apple sunucusundaki indirme bağlantısını (IPA adresi) sorup panoya kopyalar.
@interface UIViewController (BSDownloadLink)
- (void)bs_copyDownloadLinkForAppId:(long long)appId versionId:(long long)versionId;
@end
