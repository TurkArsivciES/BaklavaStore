#import "BSAppSync.h"
#import "BSLocalization.h"
#import "BSiTunesVersions.h"
#import <sys/sysctl.h>
#import <sys/stat.h>
#import <signal.h>
#import <spawn.h>
#import <mach-o/dyld.h>

extern char **environ;

@implementation BSAppSync

// Rootless (Dopamine, palera1n) ve rootful jailbreak'lerde AppSync'in installd kancası
+ (NSArray<NSString *> *)candidatePaths
{
	return @[
		@"/var/jb/Library/MobileSubstrate/DynamicLibraries/AppSyncUnified-installd.dylib",
		@"/var/jb/usr/lib/TweakInject/AppSyncUnified-installd.dylib",
		@"/Library/MobileSubstrate/DynamicLibraries/AppSyncUnified-installd.dylib",
		@"/usr/lib/TweakInject/AppSyncUnified-installd.dylib",
	];
}

+ (NSString *)dylibPath
{
	for (NSString *path in [self candidatePaths]) {
		if ([[NSFileManager defaultManager] fileExistsAtPath:path]) return path;
	}
	return nil;
}

+ (BOOL)isRootless
{
	return [[self dylibPath] hasPrefix:@"/var/jb/"];
}

// Paket yöneticisinin kaydından sürüm (paket adı yıllar içinde değişti)
+ (NSString *)version
{
	NSString *root = [self isRootless] ? @"/var/jb" : @"";
	NSString *status = [NSString stringWithContentsOfFile:[root stringByAppendingString:@"/var/lib/dpkg/status"] encoding:NSUTF8StringEncoding error:nil];
	if (!status.length) return nil;
	NSArray *ids = @[@"ai.akemi.appsyncunified", @"net.angelxwind.appsyncunified"];
	for (NSString *block in [status componentsSeparatedByString:@"\n\n"]) {
		BOOL match = NO;
		for (NSString *pkg in ids) if ([block containsString:[NSString stringWithFormat:@"Package: %@\n", pkg]]) match = YES;
		if (!match || ![block containsString:@"Status: install ok installed"]) continue;
		for (NSString *line in [block componentsSeparatedByString:@"\n"]) {
			if ([line hasPrefix:@"Version: "]) return [line substringFromIndex:9];
		}
	}
	return nil;
}

// Bir sürecin başlama zamanı (bulunamazsa 0)
static NSTimeInterval BSProcessStartTime(const char *name, pid_t *pidOut)
{
	int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0};
	size_t size = 0;
	if (sysctl(mib, 3, NULL, &size, NULL, 0) != 0 || size == 0) return 0;
	size += size / 4;
	struct kinfo_proc *procs = malloc(size);
	if (!procs) return 0;
	NSTimeInterval start = 0;
	if (sysctl(mib, 3, procs, &size, NULL, 0) == 0) {
		size_t count = size / sizeof(struct kinfo_proc);
		for (size_t i = 0; i < count; i++) {
			if (strncmp(procs[i].kp_proc.p_comm, name, MAXCOMLEN) != 0) continue;
			struct timeval tv = procs[i].kp_proc.p_starttime;
			start = tv.tv_sec + tv.tv_usec / 1e6;
			if (pidOut) *pidOut = procs[i].kp_proc.p_pid;
			break;
		}
	}
	free(procs);
	return start;
}

// Bu süreçte bir tweak yükleyicisi (ElleKit, Substrate, libhooker) var mı?
static BOOL BSTweakLoaderLoaded(void)
{
	uint32_t count = _dyld_image_count();
	for (uint32_t i = 0; i < count; i++) {
		const char *name = _dyld_get_image_name(i);
		if (!name) continue;
		if (strstr(name, "ellekit") || strstr(name, "libsubstrate") || strstr(name, "CydiaSubstrate") ||
		    strstr(name, "libhooker") || strstr(name, "TweakInject") || strstr(name, "substitute")) return YES;
	}
	return NO;
}

+ (BSAppSyncState)state
{
	NSString *path = [self dylibPath];
	if (!path) return BSAppSyncStateMissing;
	// Rootless'ta /var/jb bağlantısı yoksa jailbreak bu açılışta etkinleştirilmemiştir
	if ([path hasPrefix:@"/var/jb/"] && ![[NSFileManager defaultManager] fileExistsAtPath:@"/var/jb/usr/bin"]) return BSAppSyncStateInactive;

	struct stat st;
	NSTimeInterval changed = 0;
	if (stat(path.fileSystemRepresentation, &st) == 0) changed = MAX(st.st_mtimespec.tv_sec, st.st_ctimespec.tv_sec);
	NSTimeInterval springboard = BSProcessStartTime("SpringBoard", NULL);
	if (changed > 0 && springboard > 0 && changed > springboard) return BSAppSyncStateNeedsRespring;

	// Tweak'ler BaklavaStore'a da yükleniyorsa jailbreak etkin demektir; yüklenmiyorsa (kapatılmış ya da
	// jailbreak etkin değil) emin olamayız: dosya varsa yine de "Var" deriz, ama günlüğe yazarız.
	if (!BSTweakLoaderLoaded()) [BSiTunesVersions log:@"AppSync: %@ var; bu süreçte tweak yükleyicisi görünmüyor", path];
	return BSAppSyncStateReady;
}

+ (BOOL)isUsable
{
	BSAppSyncState s = [self state];
	return s == BSAppSyncStateReady || s == BSAppSyncStateNeedsRespring;
}

+ (NSString *)stateTitle
{
	NSString *version = [self version];
	switch ([self state]) {
		case BSAppSyncStateReady: return version ? BSLF(@"Installed · %@", version) : BSL(@"Installed");
		case BSAppSyncStateNeedsRespring: return BSL(@"Respring needed");
		case BSAppSyncStateInactive: return BSL(@"Not active");
		default: return BSL(@"Not installed");
	}
}

+ (NSString *)stateDetail
{
	switch ([self state]) {
		case BSAppSyncStateReady:
			return BSL(@"Edited IPAs (for example with a lowered minimum iOS) can be installed. Apple's old-signature App Store versions still won't open on iOS 15 and later, even if they install.");
		case BSAppSyncStateNeedsRespring:
			return BSL(@"AppSync Unified was installed after the home screen last started. Respring so the tweak loads.");
		case BSAppSyncStateInactive:
			return BSL(@"AppSync Unified is installed, but the jailbreak doesn't seem to be active right now. Run the jailbreak again.");
		default:
			return BSL(@"Only on jailbroken devices. Install AppSync Unified from your package manager (rootless: iphoneos-arm64), then respring.");
	}
}

+ (NSString *)respring
{
	NSString *root = [self isRootless] ? @"/var/jb" : @"";
	for (NSString *tool in @[@"/usr/bin/sbreload", @"/usr/bin/killall"]) {
		NSString *path = [root stringByAppendingString:tool];
		if (![[NSFileManager defaultManager] isExecutableFileAtPath:path]) continue;
		const char *argv[] = {path.fileSystemRepresentation, [tool hasSuffix:@"killall"] ? "SpringBoard" : NULL, NULL};
		pid_t pid = 0;
		int rc = posix_spawn(&pid, argv[0], NULL, NULL, (char *const *)argv, environ);
		[BSiTunesVersions log:@"Respring: %@ → %d", path, rc];
		if (rc == 0) return nil;
	}
	// Araç yoksa SpringBoard'a doğrudan sinyal: backboardd onu yeniden başlatır
	pid_t pid = 0;
	BSProcessStartTime("SpringBoard", &pid);
	if (pid > 0 && kill(pid, SIGTERM) == 0) { [BSiTunesVersions log:@"Respring: SpringBoard (%d) sonlandırıldı", pid]; return nil; }
	return BSL(@"The home screen couldn't be restarted. Respring from your jailbreak app instead.");
}

@end
