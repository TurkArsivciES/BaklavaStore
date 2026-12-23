#import "BSInstallWatcher.h"
#import "BSActivityBanner.h"
#import "BSIconLoader.h"
#import "BSLocalization.h"
#import "BSPrivate.h"
#import "BSiTunesVersions.h"
#import "BSStore.h"

NSString *const BSInstallWatcherDidChangeNotification = @"BSInstallWatcherDidChange";

// Bu kadar süre içinde ne ilerleme ne de yer tutucu simge görünmezse izleme bırakılır.
static const NSTimeInterval kBSStartTimeout = 120;
// En uzun izleme süresi (büyük oyunlar yavaş bağlantıda uzun sürebilir).
static const NSTimeInterval kBSMaxDuration = 3 * 60 * 60;

@interface BSInstallJob : NSObject
@property (nonatomic, copy) NSString *bundleId;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *label;
@property (nonatomic, copy) NSString *previousVersion;   // izleme başlarken kurulu sürüm (yoksa nil)
@property (nonatomic, strong) NSDate *started;
@property (nonatomic, assign) BOOL seenActivity;         // ilerleme ya da yer tutucu görüldü mü
@property (nonatomic, assign) double fraction;
@property (nonatomic, copy) NSString *statusText;
@property (nonatomic, copy) NSString *lastLogged;
@property (nonatomic, strong) UIImage *icon;
@property (nonatomic, assign) BOOL polling;
@end

@implementation BSInstallJob
@end

static NSMutableDictionary<NSString *, BSInstallJob *> *BSJobs;
static NSTimer *BSTimer;
static dispatch_queue_t BSQueue;

static NSString *BSBannerId(NSString *bundleId) { return [@"install:" stringByAppendingString:bundleId]; }

@implementation BSInstallWatcher

+ (void)watchBundleId:(NSString *)bundleId name:(NSString *)name artworkURL:(NSString *)artworkURL label:(NSString *)label
{
	if (bundleId.length == 0) return;
	if (!BSJobs) {
		BSJobs = [NSMutableDictionary dictionary];
		BSQueue = dispatch_queue_create("baklavastore.installwatcher", DISPATCH_QUEUE_SERIAL);
	}
	LSApplicationProxy *proxy = [NSClassFromString(@"LSApplicationProxy") applicationProxyForIdentifier:bundleId];

	BSInstallJob *job = [BSInstallJob new];
	job.bundleId = bundleId;
	job.name = name.length ? name : (proxy.localizedName ?: bundleId);
	job.label = label;
	job.previousVersion = proxy.bundleURL && ![self isPlaceholder:proxy] ? proxy.shortVersionString : nil;
	job.started = [NSDate date];
	job.fraction = -1;
	job.statusText = BSL(@"Waiting for the App Store…");
	job.icon = BSInstalledAppIcon(bundleId) ?: BSCachedRemoteIcon(artworkURL);
	BSJobs[bundleId] = job;
	[BSiTunesVersions log:@"kurulum izleme: %@ başladı (kurulu sürüm: %@)", bundleId, job.previousVersion ?: @"yok"];

	if (!job.icon && artworkURL.length) {
		BSLoadRemoteIcon(artworkURL, ^(UIImage *image) {
			if (!image || BSJobs[bundleId] != job) return;
			job.icon = image;
			[self showJob:job];
		});
	}
	[self showJob:job];
	if (!BSTimer) BSTimer = [NSTimer scheduledTimerWithTimeInterval:0.7 target:self selector:@selector(tick) userInfo:nil repeats:YES];
	[self notify:bundleId];
}

+ (void)watchAppId:(long long)appId bundleId:(NSString *)bundleId name:(NSString *)name artworkURL:(NSString *)artworkURL label:(NSString *)label
{
	if (bundleId.length) { [self watchBundleId:bundleId name:name artworkURL:artworkURL label:label]; return; }
	if (appId <= 0) return;
	[BSStore lookupAppForAppId:appId completion:^(NSDictionary *app, NSString *errorMessage) {
		dispatch_async(dispatch_get_main_queue(), ^{
			if ([app[@"bundleId"] length] == 0) { [BSiTunesVersions log:@"kurulum izleme: %lld için paket kimliği bulunamadı", appId]; return; }
			[self watchBundleId:app[@"bundleId"] name:name.length ? name : app[@"name"] artworkURL:artworkURL ?: app[@"artworkURL"] label:label];
		});
	}];
}

+ (NSString *)statusTextForBundleId:(NSString *)bundleId
{
	BSInstallJob *job = bundleId ? BSJobs[bundleId] : nil;
	return job ? job.statusText : nil;
}

+ (void)notify:(NSString *)bundleId
{
	[[NSNotificationCenter defaultCenter] postNotificationName:BSInstallWatcherDidChangeNotification object:nil userInfo:@{@"bundleId": bundleId}];
}

+ (void)showJob:(BSInstallJob *)job
{
	NSString *title = job.label.length ? [NSString stringWithFormat:@"%@ %@", job.name, job.label] : job.name;
	NSString *bundleId = job.bundleId;
	[BSActivityBanner showItem:BSBannerId(bundleId) title:title detail:job.statusText fraction:job.fraction icon:job.icon cancel:^{
		// X sadece izlemeyi bırakır; ana ekrandaki indirme sürer.
		[self stopJob:bundleId];
	} tap:nil];
}

+ (BOOL)isPlaceholder:(LSApplicationProxy *)proxy
{
	@try {
		if ([proxy respondsToSelector:NSSelectorFromString(@"isPlaceholder")]) return [[proxy valueForKey:@"placeholder"] boolValue];
		id state = [proxy respondsToSelector:NSSelectorFromString(@"appState")] ? [proxy valueForKey:@"appState"] : nil;
		if ([state respondsToSelector:NSSelectorFromString(@"isPlaceholder")]) return [[state valueForKey:@"placeholder"] boolValue];
	} @catch (NSException *e) {}
	return NO;
}

+ (void)tick
{
	if (BSJobs.count == 0) { [BSTimer invalidate]; BSTimer = nil; return; }
	for (BSInstallJob *job in BSJobs.allValues) {
		if (job.polling) continue;
		job.polling = YES;
		NSString *bundleId = job.bundleId;
		// LaunchServices çağrıları XPC ile gider; arayüz takılmasın diye arka planda yapılır.
		dispatch_async(BSQueue, ^{
			id workspace = [NSClassFromString(@"LSApplicationWorkspace") defaultWorkspace];
			NSProgress *progress = nil;
			if ([workspace respondsToSelector:@selector(installProgressForBundleID:makeSynchronous:)])
				progress = [workspace installProgressForBundleID:bundleId makeSynchronous:YES];
			LSApplicationProxy *proxy = [NSClassFromString(@"LSApplicationProxy") applicationProxyForIdentifier:bundleId];
			BOOL exists = proxy.bundleURL != nil;
			BOOL placeholder = exists && [self isPlaceholder:proxy];
			NSString *version = exists && !placeholder ? proxy.shortVersionString : nil;
			double fraction = progress ? progress.fractionCompleted : -1;
			BOOL progressDone = progress && (progress.isFinished || progress.isCancelled);
			BOOL cancelled = progress.isCancelled;
			NSString *phase = nil;
			@try { phase = [progress respondsToSelector:NSSelectorFromString(@"installPhase")] ? [[progress valueForKey:@"installPhase"] description] : nil; } @catch (NSException *e) {}
			dispatch_async(dispatch_get_main_queue(), ^{
				job.polling = NO;
				if (BSJobs[bundleId] != job) return;
				[self updateJob:job progress:(progress != nil) fraction:fraction done:progressDone cancelled:cancelled
				         exists:exists placeholder:placeholder version:version phase:phase];
			});
		});
	}
}

+ (void)updateJob:(BSInstallJob *)job progress:(BOOL)hasProgress fraction:(double)fraction done:(BOOL)progressDone cancelled:(BOOL)cancelled
           exists:(BOOL)exists placeholder:(BOOL)placeholder version:(NSString *)version phase:(NSString *)phase
{
	NSString *logLine = [NSString stringWithFormat:@"ilerleme=%@ yer_tutucu=%d sürüm=%@ aşama=%@", hasProgress ? [NSString stringWithFormat:@"%.0f%%", fraction * 100] : @"yok", placeholder, version ?: @"-", phase ?: @"-"];
	// Logu sadece durum değişince yaz (yüzde her %10'da bir).
	NSString *logKey = [NSString stringWithFormat:@"%d %d %@ %@ %d", hasProgress, placeholder, version, phase, hasProgress ? (int)(fraction * 10) : -1];
	if (![logKey isEqualToString:job.lastLogged]) {
		job.lastLogged = logKey;
		[BSiTunesVersions log:@"kurulum izleme: %@ %@", job.bundleId, logLine];
	}

	BOOL versionChanged = version && ![version isEqualToString:job.previousVersion ?: @""];
	if (hasProgress || placeholder) job.seenActivity = YES;

	// Bitti mi?
	if (versionChanged && !hasProgress) { [self finishJob:job success:YES version:version]; return; }
	if (job.seenActivity && !hasProgress && !placeholder) {
		// Aynı sürüm geri geldiyse indirme iptal edilmiş ya da başarısız olmuştur.
		if (exists && version && job.previousVersion && !versionChanged) { [self finishJob:job success:NO version:nil]; return; }
		if (exists && version) { [self finishJob:job success:YES version:version]; return; }
		if (!exists) { [self finishJob:job success:NO version:nil]; return; }
	}
	if (cancelled) { [self finishJob:job success:NO version:nil]; return; }

	NSTimeInterval elapsed = -[job.started timeIntervalSinceNow];
	if (!job.seenActivity && elapsed > kBSStartTimeout) {
		[BSiTunesVersions log:@"kurulum izleme: %@ %.0f sn içinde başlamadı", job.bundleId, elapsed];
		[BSJobs removeObjectForKey:job.bundleId];
		[BSActivityBanner finishItem:BSBannerId(job.bundleId) success:NO
		                      detail:BSL(@"No download appeared on the home screen. If the app is already installed, delete it first, or try \"Install directly\".")
		                 removeAfter:12 tap:nil];
		[self notify:job.bundleId];
		return;
	}
	if (elapsed > kBSMaxDuration) { [self stopJob:job.bundleId]; return; }

	NSString *text;
	if (hasProgress && fraction > 0 && fraction < 1) {
		job.fraction = fraction;
		text = BSLF(@"Downloading %d%%", (int)(fraction * 100));
	} else if (hasProgress && fraction >= 1) {
		job.fraction = 1;
		text = BSL(@"Installing…");
	} else if (hasProgress || placeholder) {
		job.fraction = -1;
		text = BSL(@"Waiting…");
	} else {
		job.fraction = -1;
		text = BSL(@"Waiting for the App Store…");
	}
	if (!job.icon) job.icon = BSInstalledAppIcon(job.bundleId);
	BOOL changed = ![text isEqualToString:job.statusText];
	job.statusText = text;
	if (![BSActivityBanner hasItem:BSBannerId(job.bundleId)]) [self showJob:job];
	else [BSActivityBanner updateItem:BSBannerId(job.bundleId) detail:text fraction:job.fraction];
	if (changed || hasProgress) [self notify:job.bundleId];
}

+ (void)finishJob:(BSInstallJob *)job success:(BOOL)success version:(NSString *)version
{
	NSString *bundleId = job.bundleId;
	[BSJobs removeObjectForKey:bundleId];
	[BSiTunesVersions log:@"kurulum izleme: %@ %@ (%@)", bundleId, success ? @"kuruldu" : @"bitti ama uygulama yok (iptal/başarısız)", version ?: @"-"];
	if (success) {
		[BSActivityBanner finishItem:BSBannerId(bundleId) success:YES detail:BSLF(@"Installed: %@ · Tap to open", version) removeAfter:6 tap:^{
			id workspace = [NSClassFromString(@"LSApplicationWorkspace") defaultWorkspace];
			if ([workspace respondsToSelector:@selector(openApplicationWithBundleID:)]) [workspace openApplicationWithBundleID:bundleId];
			[BSActivityBanner removeItem:BSBannerId(bundleId)];
		}];
	} else {
		[BSActivityBanner finishItem:BSBannerId(bundleId) success:NO detail:BSL(@"The installation was cancelled or failed.") removeAfter:8 tap:nil];
	}
	[self notify:bundleId];
}

+ (void)stopJob:(NSString *)bundleId
{
	if (!BSJobs[bundleId]) return;
	[BSJobs removeObjectForKey:bundleId];
	[BSActivityBanner removeItem:BSBannerId(bundleId)];
	[self notify:bundleId];
}

@end
