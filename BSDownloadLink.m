#import "BSDownloadLink.h"
#import "BSiTunesVersions.h"
#import "BSLocalization.h"
#import "UIViewController+BSAlerts.h"

@implementation UIViewController (BSDownloadLink)

- (void)bs_copyDownloadLinkForAppId:(long long)appId versionId:(long long)versionId
{
	if (appId <= 0 || versionId <= 0) {
		[self bs_showAlert:BSL(@"Couldn't get the link") message:BSL(@"Invalid version ID.")];
		return;
	}
	[self bs_showProgress:BSL(@"Asking Apple for this version's download link…")];
	__weak typeof(self) weakSelf = self;
	[BSiTunesVersions fetchItemForAppId:appId versionId:versionId completion:^(NSDictionary *item, NSString *problem) {
		UIViewController *me = weakSelf;
		if (!me) return;
		NSString *url = [item[@"URL"] isKindOfClass:[NSString class]] ? item[@"URL"] : nil;
		NSDictionary *meta = [item[@"metadata"] isKindOfClass:[NSDictionary class]] ? item[@"metadata"] : nil;
		id returned = meta[@"softwareVersionExternalIdentifier"];
		// Apple istenen sürüm yerine başka bir sürüm verdiyse yanlış bağlantı kopyalanmasın.
		if (url && [returned respondsToSelector:@selector(longLongValue)] && [returned longLongValue] != versionId) {
			[BSiTunesVersions log:@"bağlantı: sürüm %lld istendi, Apple %@ verdi; kopyalanmadı", versionId, returned];
			url = nil;
			problem = BSL(@"Apple returned a different version instead of this one.");
		}
		[me bs_hideProgressThen:^{
			if (!url) {
				[me bs_showAlert:BSL(@"Couldn't get the link")
				         message:problem ?: (item ? BSL(@"Apple no longer serves this version (it may be a 32-bit version or removed from Apple's servers).") : BSL(@"The App Store didn't return this version."))];
				return;
			}
			[UIPasteboard generalPasteboard].string = url;
			[BSiTunesVersions log:@"bağlantı: sürüm %lld için indirme adresi kopyalandı", versionId];
			[me bs_showAlert:BSL(@"Download link copied")
			         message:BSL(@"This is the address of the IPA on Apple's servers. Keep in mind:\n\n• The file is encrypted (FairPlay). On its own it won't install or open: the license data that BaklavaStore adds when downloading is missing.\n• The link stops working after a while.\n• It belongs to your Apple ID's download. Don't share it publicly.\n\nTo get a working IPA, use \"Download as IPA\" instead.")];
		}];
	}];
}

@end
