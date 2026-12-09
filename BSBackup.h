#ifndef BSBACKUP_H
#define BSBACKUP_H

@import Foundation;

// Uygulama veri yedekleri (Apps Manager benzeri).
// Yedekler /var/mobile/Documents/BaklavaStore/Backups altında klasör olarak durur:
//   <bundleId>_<tarih>/
//       Info.plist   -> bundleId, name, version, build, date
//       Data/        -> uygulamanın veri klasörünün kopyası (Documents, Library, ...)
// Böylece Filza ile de görülebilir ve elle kopyalanabilir.

@interface BSBackupInfo : NSObject
@property (nonatomic, copy) NSString *path;        // yedek klasörü
@property (nonatomic, copy) NSString *bundleId;
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *version;     // CFBundleShortVersionString
@property (nonatomic, copy) NSString *build;       // CFBundleVersion
@property (nonatomic, strong) NSDate *date;
@property (nonatomic) unsigned long long size;     // bayt
@end

@interface BSBackup : NSObject

// Yedeklerin durduğu klasör
+ (NSString *)backupsDirectory;

// Tüm yedekler, en yenisi en üstte
+ (NSArray<BSBackupInfo *> *)allBackups;

// Uygulama kurulu mu?
+ (BOOL)isInstalled:(NSString *)bundleId;

// Uygulamanın kurulu sürümü (yoksa nil)
+ (NSString *)installedVersionForBundleId:(NSString *)bundleId;

// Yedek alır. completion ana thread'de çağrılır; hata yoksa errorMessage nil.
+ (void)backupBundleId:(NSString *)bundleId
            completion:(void (^)(BSBackupInfo *backup, NSString *errorMessage))completion;

// Yedeği geri yükler (uygulama kurulu olmalı). Mevcut veriler silinir.
+ (void)restoreBackup:(BSBackupInfo *)backup
           completion:(void (^)(NSString *errorMessage))completion;

// Yedeği siler
+ (BOOL)deleteBackup:(BSBackupInfo *)backup error:(NSString **)errorMessage;

// Paylaşmak için yedeğin zip'lenmiş geçici kopyasını hazırlar
+ (void)zipBackup:(BSBackupInfo *)backup completion:(void (^)(NSURL *zipURL, NSString *errorMessage))completion;

@end

#endif /* BSBACKUP_H */
