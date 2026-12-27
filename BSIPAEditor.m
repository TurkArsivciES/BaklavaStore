#import "BSIPAEditor.h"
#import "BSZipReader.h"
#import "BSZipAppend.h"
#import "BSLocalization.h"
#import "BSiTunesVersions.h"

NSString *const BSEditKeyMinimumOS = @"MinimumOSVersion";
NSString *const BSEditKeyDeviceFamily = @"UIDeviceFamily";
NSString *const BSEditKeyCapabilities = @"UIRequiredDeviceCapabilities";
NSString *const BSEditKeyDisplayName = @"CFBundleDisplayName";
static NSString *const kBSEditsKey = @"BaklavaStoreEdits";

@implementation BSIPAEditor

// Payload/<Ad>.app/Info.plist kaydının adı
static NSString *BSInfoPlistEntry(BSZipArchive *zip)
{
	size_t count = BSZipCount(zip);
	for (size_t i = 0; i < count; i++) {
		const BSZipEntry *e = BSZipEntryAt(zip, i);
		if (!e->name) continue;
		NSString *name = [NSString stringWithUTF8String:e->name];
		NSArray *parts = [name componentsSeparatedByString:@"/"];
		if (parts.count == 3 && [parts[0] isEqualToString:@"Payload"] && [parts[1] hasSuffix:@".app"] && [parts[2] isEqualToString:@"Info.plist"]) return name;
	}
	return nil;
}

static NSData *BSReadEntry(BSZipArchive *zip, NSString *name)
{
	const BSZipEntry *e = BSZipFind(zip, name.UTF8String);
	if (!e) return nil;
	uint8_t *buf = NULL;
	int64_t len = BSZipRead(zip, e, 8 << 20, &buf);
	if (len < 0 || !buf) return nil;
	return [NSData dataWithBytesNoCopy:buf length:(NSUInteger)len freeWhenDone:YES];
}

+ (NSDictionary *)readPlistOf:(NSString *)path entry:(NSString **)entryOut format:(NSPropertyListFormat *)formatOut
{
	BSZipArchive *zip = BSZipOpen(path.fileSystemRepresentation);
	if (!zip) return nil;
	NSString *entry = BSInfoPlistEntry(zip);
	NSData *data = entry ? BSReadEntry(zip, entry) : nil;
	BSZipClose(zip);
	if (!data) return nil;
	NSPropertyListFormat format = NSPropertyListBinaryFormat_v1_0;
	id plist = [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListMutableContainersAndLeaves format:&format error:nil];
	if (![plist isKindOfClass:[NSDictionary class]]) return nil;
	if (entryOut) *entryOut = entry;
	if (formatOut) *formatOut = format;
	return plist;
}

+ (NSDictionary *)infoPlistOfIPA:(NSString *)path
{
	return [self readPlistOf:path entry:NULL format:NULL];
}

+ (NSString *)deviceOSVersion
{
	NSOperatingSystemVersion v = [NSProcessInfo processInfo].operatingSystemVersion;
	return v.patchVersion ? [NSString stringWithFormat:@"%ld.%ld.%ld", (long)v.majorVersion, (long)v.minorVersion, (long)v.patchVersion]
	                      : [NSString stringWithFormat:@"%ld.%ld", (long)v.majorVersion, (long)v.minorVersion];
}

+ (BOOL)version:(NSString *)a isNewerThan:(NSString *)b
{
	if (!a.length || !b.length) return NO;
	return [a compare:b options:NSNumericSearch] == NSOrderedDescending;
}

+ (NSString *)binaryWarningForMinimum:(NSString *)binaryMinimumOS
{
	NSString *device = [self deviceOSVersion];
	if (![self version:binaryMinimumOS isNewerThan:device]) return nil;
	return BSLF(@"⚠️ The app's executable was built for iOS %@ (this device: %@). Changing Info.plist doesn't change that, so iOS will most likely refuse to open it.", binaryMinimumOS, device);
}

+ (NSString *)describeValue:(id)value forKey:(NSString *)key
{
	if (!value || value == [NSNull null]) return BSL(@"(none)");
	if ([key isEqualToString:BSEditKeyDeviceFamily] && [value isKindOfClass:[NSArray class]]) {
		NSMutableArray *names = [NSMutableArray array];
		for (id n in value) {
			NSInteger f = [n integerValue];
			[names addObject:f == 1 ? @"iPhone" : f == 2 ? @"iPad" : [NSString stringWithFormat:@"%ld", (long)f]];
		}
		return [names componentsJoinedByString:@" + "];
	}
	if ([value isKindOfClass:[NSArray class]]) return [value count] ? [value componentsJoinedByString:@", "] : BSL(@"(none)");
	if ([value isKindOfClass:[NSDictionary class]]) {
		NSMutableArray *on = [NSMutableArray array];
		for (NSString *k in value) if ([value[k] boolValue]) [on addObject:k];
		return on.count ? [[on sortedArrayUsingSelector:@selector(compare:)] componentsJoinedByString:@", "] : BSL(@"(none)");
	}
	return [value description];
}

// Kütüphane klasöründe çakışmayan bir ad: "<ad>-edited.ipa", "<ad>-edited-2.ipa" …
static NSString *BSEditedPath(NSString *path)
{
	NSString *dir = path.stringByDeletingLastPathComponent;
	NSString *base = path.lastPathComponent.stringByDeletingPathExtension;
	NSRange r = [base rangeOfString:@"-edited" options:NSBackwardsSearch];
	if (r.location != NSNotFound) base = [base substringToIndex:r.location];
	for (int i = 1; i < 100; i++) {
		NSString *name = i == 1 ? [base stringByAppendingString:@"-edited.ipa"] : [NSString stringWithFormat:@"%@-edited-%d.ipa", base, i];
		NSString *candidate = [dir stringByAppendingPathComponent:name];
		if (![[NSFileManager defaultManager] fileExistsAtPath:candidate]) return candidate;
	}
	return [dir stringByAppendingPathComponent:[NSString stringWithFormat:@"%@-edited-%@.ipa", base, [NSUUID UUID].UUIDString]];
}

+ (NSString *)saveEditedCopyOf:(NSString *)path changes:(NSDictionary *)changes errorMessage:(NSString **)errorMessage
{
	NSString *entry = nil;
	NSPropertyListFormat format = NSPropertyListBinaryFormat_v1_0;
	NSMutableDictionary *plist = [[self readPlistOf:path entry:&entry format:&format] mutableCopy];
	if (!plist || !entry) { if (errorMessage) *errorMessage = BSL(@"The IPA's Info.plist couldn't be read."); return nil; }
	if (!changes.count) { if (errorMessage) *errorMessage = BSL(@"Nothing was changed."); return nil; }

	// Değişiklikleri uygula ve kaydını tut (önceki düzenlemelerin ilk "eski" değeri korunur)
	NSMutableDictionary *edits = [plist[kBSEditsKey] isKindOfClass:[NSDictionary class]] ? [plist[kBSEditsKey] mutableCopy] : [NSMutableDictionary dictionary];
	NSMutableDictionary *fields = [edits[@"fields"] isKindOfClass:[NSDictionary class]] ? [edits[@"fields"] mutableCopy] : [NSMutableDictionary dictionary];
	for (NSString *key in changes) {
		id newValue = changes[key];
		id oldValue = plist[key];
		NSMutableDictionary *record = [fields[key] isKindOfClass:[NSDictionary class]] ? [fields[key] mutableCopy] : [NSMutableDictionary dictionary];
		if (!record[@"old"]) record[@"old"] = [self describeValue:oldValue forKey:key];
		record[@"new"] = [self describeValue:newValue forKey:key];
		fields[key] = record;
		if (newValue == [NSNull null]) [plist removeObjectForKey:key]; else plist[key] = newValue;
	}
	edits[@"fields"] = fields;
	edits[@"date"] = [NSDate date];
	edits[@"source"] = path.lastPathComponent;
	plist[kBSEditsKey] = edits;

	NSError *serializeError = nil;
	NSData *data = [NSPropertyListSerialization dataWithPropertyList:plist format:(format == NSPropertyListXMLFormat_v1_0 ? NSPropertyListXMLFormat_v1_0 : NSPropertyListBinaryFormat_v1_0) options:0 error:&serializeError];
	if (!data) { if (errorMessage) *errorMessage = BSLF(@"Info.plist couldn't be written (%@).", serializeError.localizedDescription); return nil; }

	// Zip yeniden yazılır: eski Info.plist kaydı tamamen çıkarılır, yenisi eklenir, diğer dosyalar olduğu gibi
	// kopyalanır. (installd zip'i sırayla okuduğu için aynı adlı iki kayıt "Could not extract archive" hatası verir.)
	NSString *target = BSEditedPath(path);
	BSZipNewFile file = { entry.UTF8String, data.bytes, data.length };
	char err[256] = "";
	if (BSZipRewriteReplacing(path.fileSystemRepresentation, target.fileSystemRepresentation, &file, 1, err, sizeof(err)) != 0) {
		[[NSFileManager defaultManager] removeItemAtPath:target error:nil];
		if (errorMessage) *errorMessage = BSLF(@"The copy couldn't be written (%s).", err);
		return nil;
	}
	[BSiTunesVersions log:@"IPA düzenlendi: %@ → %@ (%@)", path.lastPathComponent, target.lastPathComponent, [changes.allKeys componentsJoinedByString:@", "]];
	return target;
}

+ (NSArray<NSString *> *)editSummaryOfIPA:(NSString *)path
{
	NSDictionary *plist = [self infoPlistOfIPA:path];
	NSDictionary *fields = [plist[kBSEditsKey] isKindOfClass:[NSDictionary class]] ? plist[kBSEditsKey][@"fields"] : nil;
	if (![fields isKindOfClass:[NSDictionary class]] || !fields.count) return nil;
	NSDictionary *labels = @{BSEditKeyMinimumOS: BSL(@"Minimum iOS"), BSEditKeyDeviceFamily: BSL(@"Device family"),
	                         BSEditKeyCapabilities: BSL(@"Required capabilities"), BSEditKeyDisplayName: BSL(@"Home screen name")};
	NSMutableArray *lines = [NSMutableArray array];
	for (NSString *key in [fields.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
		NSDictionary *r = fields[key];
		[lines addObject:[NSString stringWithFormat:@"%@: %@ → %@", labels[key] ?: key, r[@"old"] ?: @"?", r[@"new"] ?: @"?"]];
	}
	return lines;
}

@end
