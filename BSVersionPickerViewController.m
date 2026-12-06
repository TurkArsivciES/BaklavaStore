#import "BSVersionPickerViewController.h"

@interface BSVersionPickerViewController () <UISearchResultsUpdating>
@property (nonatomic, copy) NSArray<NSDictionary *> *versions;
@property (nonatomic, copy) NSArray<NSDictionary *> *filtered;
@property (nonatomic, copy) BSVersionPickerCompletion completion;
@property (nonatomic, strong) UISearchController *searchController;
@end

@implementation BSVersionPickerViewController

- (instancetype)initWithVersions:(NSArray<NSDictionary *> *)versions completion:(BSVersionPickerCompletion)completion
{
	self = [super initWithStyle:UITableViewStyleInsetGrouped];
	if (self) {
		// En yeni sürüm üstte görünsün.
		_versions = [[versions ?: @[] reverseObjectEnumerator] allObjects];
		_filtered = _versions;
		_completion = [completion copy];
	}
	return self;
}

- (void)viewDidLoad
{
	[super viewDidLoad];
	self.title = @"Sürüm Seç";
	[self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"VersionCell"];
	self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(cancelTapped)];

	self.searchController = [[UISearchController alloc] initWithSearchResultsController:nil];
	self.searchController.searchResultsUpdater = self;
	self.searchController.obscuresBackgroundDuringPresentation = NO;
	self.searchController.searchBar.placeholder = @"Sürüm ara (örn. 2.4)";
	self.navigationItem.searchController = self.searchController;
	self.navigationItem.hidesSearchBarWhenScrolling = NO;
	self.definesPresentationContext = YES;
}

- (void)cancelTapped
{
	[self dismissViewControllerAnimated:YES completion:nil];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController
{
	NSString *query = searchController.searchBar.text.lowercaseString;
	if (query.length == 0) {
		self.filtered = self.versions;
	} else {
		NSMutableArray *results = [NSMutableArray array];
		for (NSDictionary *v in self.versions) {
			NSString *haystack = [[NSString stringWithFormat:@"%@ %@", v[@"bundle_version"] ?: @"", v[@"external_identifier"] ?: @""] lowercaseString];
			if ([haystack containsString:query]) [results addObject:v];
		}
		self.filtered = results;
	}
	[self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
	return self.filtered.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
	if (self.searchController.searchBar.text.length > 0)
		return [NSString stringWithFormat:@"%lu / %lu sürüm", (unsigned long)self.filtered.count, (unsigned long)self.versions.count];
	return [NSString stringWithFormat:@"%lu sürüm bulundu", (unsigned long)self.versions.count];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
	UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"VersionCell" forIndexPath:indexPath];
	NSDictionary *v = self.filtered[indexPath.row];

	UIListContentConfiguration *content = [UIListContentConfiguration subtitleCellConfiguration];
	content.text = [NSString stringWithFormat:@"%@", v[@"bundle_version"] ?: @"?"];
	content.secondaryText = [NSString stringWithFormat:@"ID: %@", v[@"external_identifier"] ?: @"?"];
	content.textProperties.font = [UIFont monospacedDigitSystemFontOfSize:16 weight:UIFontWeightMedium];
	content.secondaryTextProperties.color = [UIColor secondaryLabelColor];
	cell.contentConfiguration = content;
	cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
	return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
	[tableView deselectRowAtIndexPath:indexPath animated:YES];
	NSDictionary *selected = self.filtered[indexPath.row];
	BSVersionPickerCompletion completion = self.completion;
	[self dismissViewControllerAnimated:YES completion:^{
		if (completion) completion(selected);
	}];
}

@end
