#import "BSRootViewController.h"
#import "BSVersionPickerViewController.h"
#import "BSStore.h"
#import "BSPrivate.h"

@interface UIImage (BSPrivate)
+ (UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)bundleIdentifier format:(int)format scale:(CGFloat)scale;
@end

typedef NS_ENUM(NSInteger, BSSection) {
	BSSectionDownload = 0,
	BSSectionInstalled,
	BSSectionCount
};

@interface BSRootViewController () <UISearchResultsUpdating>
@property (nonatomic, copy) NSArray<NSDictionary *> *apps;      // @{name, bundleId}
@property (nonatomic, copy) NSArray<NSDictionary *> *filteredApps;
@property (nonatomic, strong) NSCache *iconCache;
@property (nonatomic, strong) UISearchController *searchController;
@property (nonatomic, strong) UIAlertController *progressAlert;
@end

@implementation BSRootViewController

- (instancetype)init
{
	return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad
{
	[super viewDidLoad];
	self.title = @"BaklavaStore";
	self.iconCache = [NSCache new];
	[self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"Cell"];

	self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
	self.searchController.searchResultsUpdater = self;
	self.searchController.obscuresBackgroundDuringPresentation = NO;
	self.searchController.searchBar.placeholder = @"Kurulu uygulamalarda ara";
	self.navigationItem.searchController = self.searchController;
	self.definesPresentationContext = YES;

	self.refreshControl = [UIRefreshControl new];
	[self.refreshControl addTarget:self action:@selector(reloadApps) forControlEvents:UIControlEventValueChanged];

	[[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(reloadApps) name:UIApplicationWillEnterForegroundNotification object:nil];
	[self reloadApps];
}

#pragma mark - Kurulu uygulamalar

- (void)reloadApps
{
	NSMutableArray *list = [NSMutableArray array];
	id workspace = [NSClassFromString(@"LSApplicationWorkspace") defaultWorkspace];

	void (^addProxy)(LSApplicationProxy *) = ^(LSApplicationProxy *proxy) {
		NSString *bundleId = proxy.bundleIdentifier;
		if (bundleId.length == 0 || [bundleId hasPrefix:@"com.apple."]) return;
		[list addObject:@{@"name": proxy.localizedName ?: bundleId, @"bundleId": bundleId}];
	};

	if ([workspace respondsToSelector:@selector(enumerateApplicationsOfType:block:)]) {
		// 0 = kullanıcı uygulamaları
		[workspace enumerateApplicationsOfType:0 block:addProxy];
	} else if ([workspace respondsToSelector:@selector(allInstalledApplications)]) {
		for (LSApplicationProxy *proxy in [workspace allInstalledApplications]) addProxy(proxy);
	}

	[list sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
		return [a[@"name"] localizedCaseInsensitiveCompare:b[@"name"]];
	}];
	self.apps = list;
	[self updateSearchResultsForSearchController:self.searchController];
	[self.refreshControl endRefreshing];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController
{
	NSString *query = searchController.searchBar.text;
	if (query.length == 0) {
		self.filteredApps = self.apps;
	} else {
		NSPredicate *p = [NSPredicate predicateWithFormat:@"name CONTAINS[cd] %@ OR bundleId CONTAINS[cd] %@", query, query];
		self.filteredApps = [self.apps filteredArrayUsingPredicate:p];
	}
	[self.tableView reloadData];
}

- (UIImage *)iconForBundleId:(NSString *)bundleId
{
	UIImage *cached = [self.iconCache objectForKey:bundleId];
	if (cached) return cached;
	UIImage *icon = nil;
	if ([UIImage respondsToSelector:@selector(_applicationIconImageForBundleIdentifier:format:scale:)])
		icon = [UIImage _applicationIconImageForBundleIdentifier:bundleId format:0 scale:[UIScreen mainScreen].scale];
	if (!icon) icon = [UIImage systemImageNamed:@"app.dashed"];
	[self.iconCache setObject:icon forKey:bundleId];
	return icon;
}

#pragma mark - Tablo

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
	return BSSectionCount;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
	return section == BSSectionDownload ? 1 : self.filteredApps.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
	return section == BSSectionDownload ? @"İndir" : [NSString stringWithFormat:@"Kurulu Uygulamalar (%lu)", (unsigned long)self.filteredApps.count];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
	if (section != BSSectionDownload) return nil;
	NSString *version = [NSBundle mainBundle].infoDictionary[@"CFBundleShortVersionString"] ?: @"1.0";
	return [NSString stringWithFormat:@"BaklavaStore v%@\nMuffinStore (Mineek) temel alınmıştır · GPL-3.0\nUygulamalar, cihazda App Store'a giriş yapılmış hesapla indirilir.", version];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
	UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Cell" forIndexPath:indexPath];
	UIListContentConfiguration *content = [UIListContentConfiguration subtitleCellConfiguration];

	if (indexPath.section == BSSectionDownload) {
		content.text = @"Link veya ID ile indir";
		content.secondaryText = @"App Store linki ya da uygulama ID'si gir";
		content.image = [UIImage systemImageNamed:@"arrow.down.circle.fill"];
		content.textProperties.color = [UIColor systemBlueColor];
		cell.accessoryType = UITableViewCellAccessoryNone;
	} else {
		NSDictionary *app = self.filteredApps[indexPath.row];
		content.text = app[@"name"];
		content.secondaryText = app[@"bundleId"];
		content.secondaryTextProperties.color = [UIColor secondaryLabelColor];
		content.image = [self iconForBundleId:app[@"bundleId"]];
		content.imageProperties.maximumSize = CGSizeMake(40, 40);
		content.imageProperties.cornerRadius = 9;
		cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
	}
	content.secondaryTextProperties.color = [UIColor secondaryLabelColor];
	cell.contentConfiguration = content;
	return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
	[tableView deselectRowAtIndexPath:indexPath animated:YES];
	if (indexPath.section == BSSectionDownload) {
		[self promptForLink];
		return;
	}
	NSDictionary *app = self.filteredApps[indexPath.row];
	[self showProgress:@"Uygulama App Store'da aranıyor…"];
	[BSStore lookupAppIdForBundleId:app[@"bundleId"] completion:^(long long appId, NSString *errorMessage) {
		[self hideProgressThen:^{
			if (errorMessage) [self showAlert:@"Hata" message:errorMessage];
			else [self chooseVersionForAppId:appId name:app[@"name"]];
		}];
	}];
}

#pragma mark - Akış

- (void)promptForLink
{
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Uygulama" message:@"App Store linkini veya uygulama ID'sini gir" preferredStyle:UIAlertControllerStyleAlert];
	[alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
		tf.placeholder = @"https://apps.apple.com/app/id123456789";
		tf.clearButtonMode = UITextFieldViewModeWhileEditing;
		tf.autocorrectionType = UITextAutocorrectionTypeNo;
		tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
	}];
	[alert addAction:[UIAlertAction actionWithTitle:@"İptal" style:UIAlertActionStyleCancel handler:nil]];
	[alert addAction:[UIAlertAction actionWithTitle:@"Devam" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
		long long appId = [BSStore appIdFromLink:alert.textFields.firstObject.text];
		if (appId <= 0) [self showAlert:@"Geçersiz link" message:@"Linkte \"/id123456\" kısmı bulunamadı."];
		else [self chooseVersionForAppId:appId name:nil];
	}]];
	[self presentViewController:alert animated:YES completion:nil];
}

- (void)chooseVersionForAppId:(long long)appId name:(NSString *)name
{
	NSString *title = name ?: [NSString stringWithFormat:@"ID %lld", appId];
	UIAlertController *sheet = [UIAlertController alertControllerWithTitle:title message:@"Hangi sürümü indirmek istiyorsun?" preferredStyle:UIAlertControllerStyleActionSheet];
	[sheet addAction:[UIAlertAction actionWithTitle:@"Sürüm listesinden seç" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		[self showVersionListForAppId:appId];
	}]];
	[sheet addAction:[UIAlertAction actionWithTitle:@"Sürüm ID'sini elle gir" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		[self promptVersionIdForAppId:appId];
	}]];
	[sheet addAction:[UIAlertAction actionWithTitle:@"En güncel sürümü indir" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		[self startDownloadAppId:appId versionId:0 label:@"en güncel sürüm"];
	}]];
	[sheet addAction:[UIAlertAction actionWithTitle:@"İptal" style:UIAlertActionStyleCancel handler:nil]];

	// iPad'de action sheet'in bir kaynağa ihtiyacı var.
	sheet.popoverPresentationController.sourceView = self.view;
	sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
	sheet.popoverPresentationController.permittedArrowDirections = 0;
	[self presentViewController:sheet animated:YES completion:nil];
}

- (void)showVersionListForAppId:(long long)appId
{
	[self showProgress:@"Sürüm listesi alınıyor…"];
	[BSStore fetchVersionsForAppId:appId completion:^(NSArray<NSDictionary *> *versions, NSString *errorMessage) {
		[self hideProgressThen:^{
			if (errorMessage) { [self showAlert:@"Liste alınamadı" message:errorMessage]; return; }
			BSVersionPickerViewController *picker = [[BSVersionPickerViewController alloc] initWithVersions:versions completion:^(NSDictionary *v) {
				long long versionId = [[NSString stringWithFormat:@"%@", v[@"external_identifier"]] longLongValue];
				[self startDownloadAppId:appId versionId:versionId label:[NSString stringWithFormat:@"%@", v[@"bundle_version"] ?: @"seçilen sürüm"]];
			}];
			UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:picker];
			UISheetPresentationController *sheet = nav.sheetPresentationController;
			if (sheet) {
				sheet.detents = @[[UISheetPresentationControllerDetent mediumDetent], [UISheetPresentationControllerDetent largeDetent]];
				sheet.prefersGrabberVisible = YES;
			}
			[self presentViewController:nav animated:YES completion:nil];
		}];
	}];
}

- (void)promptVersionIdForAppId:(long long)appId
{
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Sürüm ID" message:@"İndirmek istediğin sürümün ID'sini (external identifier) gir" preferredStyle:UIAlertControllerStyleAlert];
	[alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
		tf.placeholder = @"örn. 862512345";
		tf.keyboardType = UIKeyboardTypeNumberPad;
	}];
	[alert addAction:[UIAlertAction actionWithTitle:@"İptal" style:UIAlertActionStyleCancel handler:nil]];
	[alert addAction:[UIAlertAction actionWithTitle:@"İndir" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
		long long versionId = [alert.textFields.firstObject.text longLongValue];
		if (versionId <= 0) [self showAlert:@"Geçersiz ID" message:@"Sürüm ID'si sadece rakamlardan oluşmalı."];
		else [self startDownloadAppId:appId versionId:versionId label:[NSString stringWithFormat:@"ID %lld", versionId]];
	}]];
	[self presentViewController:alert animated:YES completion:nil];
}

- (void)startDownloadAppId:(long long)appId versionId:(long long)versionId label:(NSString *)label
{
	[self showProgress:[NSString stringWithFormat:@"İstek gönderiliyor (%@)…", label]];
	[BSStore downloadAppId:appId versionId:versionId completion:^(NSString *errorMessage) {
		[self hideProgressThen:^{
			if (errorMessage) [self showAlert:@"İndirme başarısız" message:errorMessage];
			else [self showAlert:@"İstek gönderildi" message:@"İndirme arka planda başlayacak; ana ekrandan takip edebilirsin. Uygulama zaten kuruluysa önce silmen gerekebilir."];
		}];
	}];
}

#pragma mark - Uyarılar

- (void)showAlert:(NSString *)title message:(NSString *)message
{
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:@"Tamam" style:UIAlertActionStyleDefault handler:nil]];
	UIViewController *top = self.presentedViewController ?: self;
	[top presentViewController:alert animated:YES completion:nil];
}

- (void)showProgress:(NSString *)message
{
	if (self.progressAlert) { self.progressAlert.message = message; return; }
	self.progressAlert = [UIAlertController alertControllerWithTitle:@"Lütfen bekle" message:[message stringByAppendingString:@"\n\n"] preferredStyle:UIAlertControllerStyleAlert];
	UIActivityIndicatorView *spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
	spinner.translatesAutoresizingMaskIntoConstraints = NO;
	[spinner startAnimating];
	[self.progressAlert.view addSubview:spinner];
	[NSLayoutConstraint activateConstraints:@[
		[spinner.centerXAnchor constraintEqualToAnchor:self.progressAlert.view.centerXAnchor],
		[spinner.bottomAnchor constraintEqualToAnchor:self.progressAlert.view.bottomAnchor constant:-16]
	]];
	[self presentViewController:self.progressAlert animated:YES completion:nil];
}

- (void)hideProgressThen:(void (^)(void))next
{
	UIAlertController *alert = self.progressAlert;
	self.progressAlert = nil;
	if (alert && self.presentedViewController == alert) [self dismissViewControllerAnimated:YES completion:next];
	else if (next) next();
}

@end
