#import "BSIPAEditViewController.h"
#import "BSIPAEditor.h"
#import "BSAppSync.h"
#import "BSIPALibrary.h"
#import "BSLocalization.h"
#import "UIViewController+BSAlerts.h"

typedef NS_ENUM(NSInteger, BSEditSection) {
	BSEditSectionMinimumOS = 0,
	BSEditSectionFamily,
	BSEditSectionCapabilities,
	BSEditSectionName,
	BSEditSectionCount
};

@interface BSIPAEditViewController () <UITextFieldDelegate>
@property (nonatomic, copy) NSString *path;
@property (nonatomic, copy) NSDictionary *original;
@property (nonatomic, copy) NSString *minimumOS;
@property (nonatomic, strong) NSArray<NSNumber *> *family;            // nil: alan yok
@property (nonatomic, strong) NSArray<NSString *> *capabilityNames;   // gösterilen sırayla
@property (nonatomic, strong) NSMutableSet<NSString *> *removedCapabilities;
@property (nonatomic, copy) NSString *displayName;
@property (nonatomic, copy) NSString *binaryMinimumOS;   // asıl dosyanın derlendiği iOS
@end

@implementation BSIPAEditViewController

- (instancetype)initWithIPAPath:(NSString *)path
{
	if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {
		_path = [path copy];
		_removedCapabilities = [NSMutableSet set];
	}
	return self;
}

- (NSString *)deviceOS
{
	NSOperatingSystemVersion v = [NSProcessInfo processInfo].operatingSystemVersion;
	return v.patchVersion ? [NSString stringWithFormat:@"%ld.%ld.%ld", (long)v.majorVersion, (long)v.minorVersion, (long)v.patchVersion]
	                      : [NSString stringWithFormat:@"%ld.%ld", (long)v.majorVersion, (long)v.minorVersion];
}

- (void)viewDidLoad
{
	[super viewDidLoad];
	self.title = BSL(@"Edit Info.plist");
	[self.tableView registerClass:[UITableViewCell class] forCellReuseIdentifier:@"Cell"];
	self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(cancel)];
	self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:BSL(@"Save copy") style:UIBarButtonItemStyleDone target:self action:@selector(save)];
	self.tableView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;

	self.original = [BSIPAEditor infoPlistOfIPA:self.path];
	if (!self.original) {
		self.navigationItem.rightBarButtonItem.enabled = NO;
		return;
	}
	self.minimumOS = [self.original[BSEditKeyMinimumOS] description] ?: @"";
	id family = self.original[BSEditKeyDeviceFamily];
	if ([family isKindOfClass:[NSArray class]]) self.family = family;
	else if ([family isKindOfClass:[NSNumber class]]) self.family = @[family];
	id caps = self.original[BSEditKeyCapabilities];
	if ([caps isKindOfClass:[NSArray class]]) self.capabilityNames = caps;
	else if ([caps isKindOfClass:[NSDictionary class]]) {
		NSMutableArray *on = [NSMutableArray array];
		for (NSString *k in caps) if ([caps[k] boolValue]) [on addObject:k];
		self.capabilityNames = [on sortedArrayUsingSelector:@selector(compare:)];
	} else self.capabilityNames = @[];
	self.displayName = self.original[BSEditKeyDisplayName] ?: @"";
	self.binaryMinimumOS = [BSIPALibrary infoForPath:self.path].binaryMinimumOS;
}

#pragma mark - Kaydet

- (void)cancel
{
	[self dismissViewControllerAnimated:YES completion:nil];
}

- (NSDictionary *)changes
{
	NSMutableDictionary *changes = [NSMutableDictionary dictionary];
	NSString *minOS = [self.minimumOS stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
	if (minOS.length && ![minOS isEqualToString:[self.original[BSEditKeyMinimumOS] description] ?: @""]) changes[BSEditKeyMinimumOS] = minOS;

	id originalFamily = self.original[BSEditKeyDeviceFamily];
	NSArray *originalList = [originalFamily isKindOfClass:[NSArray class]] ? originalFamily : (originalFamily ? @[originalFamily] : nil);
	if (self.family && ![self.family isEqualToArray:originalList ?: @[]]) changes[BSEditKeyDeviceFamily] = self.family;

	if (self.removedCapabilities.count) {
		id caps = self.original[BSEditKeyCapabilities];
		if ([caps isKindOfClass:[NSArray class]]) {
			NSMutableArray *kept = [caps mutableCopy];
			[kept removeObjectsInArray:self.removedCapabilities.allObjects];
			changes[BSEditKeyCapabilities] = kept;
		} else if ([caps isKindOfClass:[NSDictionary class]]) {
			NSMutableDictionary *kept = [caps mutableCopy];
			[kept removeObjectsForKeys:self.removedCapabilities.allObjects];
			changes[BSEditKeyCapabilities] = kept;
		}
	}

	NSString *name = [self.displayName stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceCharacterSet]];
	if (![name isEqualToString:self.original[BSEditKeyDisplayName] ?: @""]) changes[BSEditKeyDisplayName] = name.length ? name : [NSNull null];
	return changes;
}

- (void)save
{
	[self.view endEditing:YES];
	NSDictionary *changes = [self changes];
	if (!changes.count) { [self bs_showAlert:BSL(@"Nothing was changed.") message:nil]; return; }
	NSString *minOS = changes[BSEditKeyMinimumOS];
	if (minOS && ![[NSPredicate predicateWithFormat:@"SELF MATCHES %@", @"^[0-9]+(\\.[0-9]+){0,2}$"] evaluateWithObject:minOS]) {
		[self bs_showAlert:BSL(@"Invalid iOS version") message:BSL(@"Write it like 15.0 or 16.5.")];
		return;
	}
	[self bs_showProgress:BSL(@"Saving the edited copy…")];
	NSString *path = self.path;
	dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
		NSString *problem = nil;
		NSString *newPath = [BSIPAEditor saveEditedCopyOf:path changes:changes errorMessage:&problem];
		dispatch_async(dispatch_get_main_queue(), ^{
			[self bs_hideProgressThen:^{
				if (!newPath) { [self bs_showAlert:BSL(@"Couldn't save the copy") message:problem]; return; }
				void (^saved)(NSString *) = self.onSaved;
				[self dismissViewControllerAnimated:YES completion:^{ if (saved) saved(newPath); }];
			}];
		});
	});
}

#pragma mark - Tablo

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
	return self.original ? BSEditSectionCount : 1;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
	if (!self.original) return 1;
	switch (section) {
		case BSEditSectionMinimumOS: return 2;
		case BSEditSectionFamily: return self.family ? 3 : 1;
		case BSEditSectionCapabilities: return MAX((NSInteger)self.capabilityNames.count, 1);
		default: return 1;
	}
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
	if (!self.original) return nil;
	switch (section) {
		case BSEditSectionMinimumOS: return BSL(@"Minimum iOS");
		case BSEditSectionFamily: return BSL(@"Device family");
		case BSEditSectionCapabilities: return BSL(@"Required capabilities");
		default: return BSL(@"Home screen name");
	}
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
	if (!self.original) return BSL(@"The IPA's Info.plist couldn't be read.");
	switch (section) {
		case BSEditSectionMinimumOS: {
			NSMutableArray *notes = [NSMutableArray arrayWithObject:BSLF(@"Original: %@ · This device: iOS %@. Lowering it only helps if the app doesn't really use newer iOS features; otherwise it crashes.", [self.original[BSEditKeyMinimumOS] description] ?: @"?", [self deviceOS])];
			if (self.binaryMinimumOS) {
				NSString *warn = [BSIPAEditor binaryWarningForMinimum:self.binaryMinimumOS];
				[notes addObject:warn ?: BSLF(@"The executable was built for iOS %@, which this device can run.", self.binaryMinimumOS)];
			}
			return [notes componentsJoinedByString:@"\n\n"];
		}
		case BSEditSectionFamily:
			return self.family ? BSL(@"An iPhone-only app can run full screen on iPad (or the other way round). The layout may not fit.") : BSL(@"This IPA doesn't declare a device family.");
		case BSEditSectionCapabilities:
			return self.capabilityNames.count ? BSL(@"Turn off a capability to remove the requirement, for example when the app asks for hardware this device doesn't have but doesn't really need it.") : nil;
		default: {
			NSMutableArray *notes = [NSMutableArray arrayWithObject:BSL(@"Useful to tell two versions of the same app apart.")];
			[notes addObject:BSL(@"The original IPA isn't changed: a copy is saved to the Library. The copy can only be installed with AppSync Unified (jailbreak). The bundle ID can't be changed, as that would break the app.")];
			if (![BSAppSync isUsable]) [notes addObject:BSLF(@"AppSync Unified on this device: %@.", [BSAppSync stateTitle])];
			return [notes componentsJoinedByString:@"\n\n"];
		}
	}
}

- (UITextField *)textFieldWithText:(NSString *)text placeholder:(NSString *)placeholder tag:(NSInteger)tag
{
	UITextField *field = [[UITextField alloc] initWithFrame:CGRectMake(0, 0, 200, 32)];
	field.text = text;
	field.placeholder = placeholder;
	field.textAlignment = NSTextAlignmentRight;
	field.clearButtonMode = UITextFieldViewModeWhileEditing;
	field.tag = tag;
	field.delegate = self;
	[field addTarget:self action:@selector(fieldChanged:) forControlEvents:UIControlEventEditingChanged];
	return field;
}

- (void)fieldChanged:(UITextField *)field
{
	if (field.tag == 1) self.minimumOS = field.text;
	else self.displayName = field.text;
}

- (BOOL)textFieldShouldReturn:(UITextField *)textField
{
	[textField resignFirstResponder];
	return YES;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
	UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"Cell" forIndexPath:indexPath];
	cell.accessoryView = nil;
	cell.accessoryType = UITableViewCellAccessoryNone;
	cell.selectionStyle = UITableViewCellSelectionStyleNone;
	UIListContentConfiguration *content = [UIListContentConfiguration valueCellConfiguration];
	if (!self.original) {
		content.text = BSL(@"The IPA's Info.plist couldn't be read.");
		cell.contentConfiguration = content;
		return cell;
	}
	switch (indexPath.section) {
		case BSEditSectionMinimumOS:
			if (indexPath.row == 0) {
				content.text = @"MinimumOSVersion";
				UITextField *field = [self textFieldWithText:self.minimumOS placeholder:@"15.0" tag:1];
				field.keyboardType = UIKeyboardTypeDecimalPad;
				cell.accessoryView = field;
			} else {
				content.text = BSLF(@"Use this device's iOS (%@)", [self deviceOS]);
				content.textProperties.color = self.view.tintColor;
				cell.selectionStyle = UITableViewCellSelectionStyleDefault;
			}
			break;
		case BSEditSectionFamily: {
			if (!self.family) { content.text = BSL(@"(none)"); break; }
			NSArray *options = @[@[@1], @[@2], @[@1, @2]];
			NSArray *titles = @[@"iPhone", @"iPad", BSL(@"iPhone and iPad")];
			content.text = titles[indexPath.row];
			NSSet *current = [NSSet setWithArray:self.family];
			cell.accessoryType = [current isEqualToSet:[NSSet setWithArray:options[indexPath.row]]] ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
			cell.selectionStyle = UITableViewCellSelectionStyleDefault;
			break;
		}
		case BSEditSectionCapabilities: {
			if (!self.capabilityNames.count) { content.text = BSL(@"(none)"); break; }
			NSString *name = self.capabilityNames[indexPath.row];
			content.text = name;
			UISwitch *toggle = [UISwitch new];
			toggle.on = ![self.removedCapabilities containsObject:name];
			[toggle addAction:[UIAction actionWithHandler:^(UIAction *a) {
				if (((UISwitch *)a.sender).isOn) [self.removedCapabilities removeObject:name];
				else [self.removedCapabilities addObject:name];
			}] forControlEvents:UIControlEventValueChanged];
			cell.accessoryView = toggle;
			break;
		}
		default: {
			content.text = @"CFBundleDisplayName";
			NSString *fallback = self.original[@"CFBundleName"] ?: @"";
			cell.accessoryView = [self textFieldWithText:self.displayName placeholder:fallback tag:2];
			break;
		}
	}
	cell.contentConfiguration = content;
	return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
	[tableView deselectRowAtIndexPath:indexPath animated:YES];
	if (!self.original) return;
	if (indexPath.section == BSEditSectionMinimumOS && indexPath.row == 1) {
		self.minimumOS = [self deviceOS];
		[tableView reloadRowsAtIndexPaths:@[[NSIndexPath indexPathForRow:0 inSection:BSEditSectionMinimumOS]] withRowAnimation:UITableViewRowAnimationNone];
	} else if (indexPath.section == BSEditSectionFamily && self.family) {
		self.family = @[@[@1], @[@2], @[@1, @2]][indexPath.row];
		[tableView reloadSections:[NSIndexSet indexSetWithIndex:BSEditSectionFamily] withRowAnimation:UITableViewRowAnimationNone];
	}
}

@end
