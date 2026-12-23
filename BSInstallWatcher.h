#ifndef BSINSTALLWATCHER_H
#define BSINSTALLWATCHER_H

@import UIKit;

// App Store'a gönderilen bir kurulumu (ana ekranda inen sürümü) BaklavaStore içinden izler.
// İlerleme LaunchServices'ten okunur (installProgressForBundleID), üstteki kartta ve
// kurulu uygulama satırında gösterilir. Sadece Apple'ın cihazdaki servisleri kullanılır.

extern NSString *const BSInstallWatcherDidChangeNotification;   // userInfo: bundleId

@interface BSInstallWatcher : NSObject

// name/artworkURL/label sadece kartta gösterilir; artworkURL nil olabilir.
+ (void)watchBundleId:(NSString *)bundleId name:(NSString *)name artworkURL:(NSString *)artworkURL label:(NSString *)label;

// bundleId bilinmiyorsa önce App Store'dan (appId ile) bulunur.
+ (void)watchAppId:(long long)appId bundleId:(NSString *)bundleId name:(NSString *)name artworkURL:(NSString *)artworkURL label:(NSString *)label;

// İzleniyorsa satırda gösterilecek kısa metin (ör. "İndiriliyor %42"); değilse nil.
+ (NSString *)statusTextForBundleId:(NSString *)bundleId;

@end

#endif /* BSINSTALLWATCHER_H */
