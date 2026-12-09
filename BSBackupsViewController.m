#import "BSBackupsViewController.h"
#import "BSBackup.h"

@interface UIImage (BSBackupsPrivate)
+ (UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)bundleIdentifier format:(int)format scale:(CGFloat)scale;
@end

@interface BSBackupsViewController ()
@property (nonatomic, copy) NSString *bundleId;
@property (nonatomic, copy) NSArray<BSBackupInfo *> *backups;
@property (nonatomic, strong) NSDateFormatter *dateFormatter;
@property (nonatomic, strong) UIAlertController *progressAlert;
@end

@implementation BSBackupsViewController

- (instancetype)initWithBundleId:(NSString *)bundleId
{
	self = [super initWithStyle:UITableViewStyleInsetGrouped];
	if (self) _bundleId = [bundleId copy];
	return self;
}

- (instancetype)init
{
	return [self initWithBundleId:nil];
}

- (void)viewDidLoad
{
	[super viewDidLoad];
	self.title = @"Yedekler";
	self.dateFormatter = [NSDateFormatter new];
	self.dateFormatter.dateStyle = NSDateFormatterMediumStyle;
	self.dateFormatter.timeStyle = NSDateFormatterShortStyle;
	[self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"Cell"];
	self.refreshControl = [UIRefreshControl new];
	[self.refreshControl addTarget:self action:@selector(reload) forControlEvents:UIControlEventValueChanged];
}

- (void)viewWillAppear:(BOOL)animated
{
	[super viewWillAppear:animated];
	[self reload];
}

- (void)reload
{
	NSArray *all = [BSBackup allBackups];
	if (self.bundleId) {
		all = [all filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"bundleId == %@", self.bundleId]];
	}
	self.backups = all;
	[self.refreshControl endRefreshing];
	[self.tableView reloadData];
}

#pragma mark - Tablo

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
	return self.backups.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
	return [NSString stringWithFormat:@"%lu yedek", (unsigned long)self.backups.count];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
	if (self.backups.count == 0) return @"Henüz yedek yok. Ana ekranda bir uygulamaya dokunup \"Verileri yedekle\"yi seç.";
	return [NSString stringWithFormat:@"Yedekler şurada duruyor:\n%@", [BSBackup backupsDirectory]];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
	UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Cell" forIndexPath:indexPath];
	BSBackupInfo *b = self.backups[indexPath.row];

	UIListContentConfiguration *content = [UIListContentConfiguration subtitleCellConfiguration];
	content.text = b.name;
	NSMutableArray *parts = [NSMutableArray array];
	if (b.version) [parts addObject:[NSString stringWithFormat:@"v%@", b.version]];
	if (b.date) [parts addObject:[self.dateFormatter stringFromDate:b.date]];
	[parts addObject:[NSByteCountFormatter stringFromByteCount:(long long)b.size countStyle:NSByteCountFormatterCountStyleFile]];
	content.secondaryText = [parts componentsJoinedByString:@" · "];
	content.secondaryTextProperties.color = [UIColor secondaryLabelColor];

	UIImage *icon = nil;
	if ([UIImage respondsToSelector:@selector(_applicationIconImageForBundleIdentifier:format:scale:)])
		icon = [UIImage _applicationIconImageForBundleIdentifier:b.bundleId format:0 scale:[UIScreen mainScreen].scale];
	content.image = icon ?: [UIImage systemImageNamed:@"archivebox"];
	content.imageProperties.maximumSize = CGSizeMake(40, 40);
	content.imageProperties.reservedLayoutSize = CGSizeMake(40, 40);
	content.imageProperties.cornerRadius = 9;
	cell.contentConfiguration = content;
	cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
	return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
	[tableView deselectRowAtIndexPath:indexPath animated:YES];
	BSBackupInfo *b = self.backups[indexPath.row];
	UITableViewCell *cell = [tableView cellForRowAtIndexPath:indexPath];

	UIAlertController *sheet = [UIAlertController alertControllerWithTitle:b.name message:b.version ? [NSString stringWithFormat:@"Yedek sürümü: %@", b.version] : nil preferredStyle:UIAlertControllerStyleActionSheet];
	[sheet addAction:[UIAlertAction actionWithTitle:@"Geri yükle" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		[self confirmRestore:b];
	}]];
	[sheet addAction:[UIAlertAction actionWithTitle:@"Paylaş (.zip)" style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
		[self share:b fromView:cell];
	}]];
	[sheet addAction:[UIAlertAction actionWithTitle:@"Sil" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
		[self confirmDelete:b];
	}]];
	[sheet addAction:[UIAlertAction actionWithTitle:@"İptal" style:UIAlertActionStyleCancel handler:nil]];
	sheet.popoverPresentationController.sourceView = cell ?: self.view;
	sheet.popoverPresentationController.sourceRect = cell ? cell.bounds : CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
	[self presentViewController:sheet animated:YES completion:nil];
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle forRowAtIndexPath:(NSIndexPath *)indexPath
{
	if (editingStyle == UITableViewCellEditingStyleDelete) [self confirmDelete:self.backups[indexPath.row]];
}

#pragma mark - İşlemler

- (void)confirmRestore:(BSBackupInfo *)b
{
	NSString *installed = [BSBackup installedVersionForBundleId:b.bundleId];
	if (![BSBackup isInstalled:b.bundleId]) {
		[self showAlert:@"Uygulama kurulu değil" message:@"Verileri geri yüklemek için önce uygulamayı kurman gerekiyor. Ana ekrandan \"Link veya ID ile indir\" ile kurabilirsin."];
		return;
	}

	NSMutableString *msg = [NSMutableString stringWithString:@"Uygulamanın şu anki verileri silinip yedektekilerle değiştirilecek. Geri yüklemeden önce uygulamayı uygulama değiştiriciden kapat."];
	if (b.version && installed && ![b.version isEqualToString:installed]) {
		[msg appendFormat:@"\n\n⚠️ Sürümler farklı: yedek %@, kurulu %@. Uygulama bu verileri okuyamayabilir.", b.version, installed];
	}
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Geri yüklensin mi?" message:msg preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:@"İptal" style:UIAlertActionStyleCancel handler:nil]];
	[alert addAction:[UIAlertAction actionWithTitle:@"Geri yükle" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
		[self showProgress:@"Veriler geri yükleniyor…"];
		[BSBackup restoreBackup:b completion:^(NSString *errorMessage) {
			[self hideProgressThen:^{
				if (errorMessage) [self showAlert:@"Geri yüklenemedi" message:errorMessage];
				else [self showAlert:@"Tamam" message:[NSString stringWithFormat:@"%@ verileri geri yüklendi. Uygulamayı açabilirsin.", b.name]];
			}];
		}];
	}]];
	[self presentViewController:alert animated:YES completion:nil];
}

- (void)confirmDelete:(BSBackupInfo *)b
{
	UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Yedek silinsin mi?" message:@"Bu işlem geri alınamaz." preferredStyle:UIAlertControllerStyleAlert];
	[alert addAction:[UIAlertAction actionWithTitle:@"İptal" style:UIAlertActionStyleCancel handler:nil]];
	[alert addAction:[UIAlertAction actionWithTitle:@"Sil" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *a) {
		NSString *error = nil;
		if (![BSBackup deleteBackup:b error:&error]) [self showAlert:@"Silinemedi" message:error];
		[self reload];
	}]];
	[self presentViewController:alert animated:YES completion:nil];
}

- (void)share:(BSBackupInfo *)b fromView:(UIView *)view
{
	[self showProgress:@"Yedek paketleniyor…"];
	[BSBackup zipBackup:b completion:^(NSURL *zipURL, NSString *errorMessage) {
		[self hideProgressThen:^{
			if (!zipURL) { [self showAlert:@"Paketlenemedi" message:errorMessage]; return; }
			UIActivityViewController *vc = [[UIActivityViewController alloc] initWithActivityItems:@[zipURL] applicationActivities:nil];
			vc.popoverPresentationController.sourceView = view ?: self.view;
			vc.popoverPresentationController.sourceRect = view ? view.bounds : CGRectMake(CGRectGetMidX(self.view.bounds), CGRectGetMidY(self.view.bounds), 1, 1);
			[self presentViewController:vc animated:YES completion:nil];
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
