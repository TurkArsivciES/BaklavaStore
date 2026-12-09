#ifndef BSZIP_H
#define BSZIP_H

@import Foundation;

// Basit zip oluşturucu (sıkıştırmasız "stored" yöntemi, harici kütüphane gerektirmez).
// - 4 GB'tan büyük dosyalar ve 65535'ten fazla dosya için ZIP64 kullanır.
// - Dosya izinlerini (örn. çalıştırılabilir dosyaların 0755 izni) korur.
// - Kısayolları (symlink) ve okunamayan dosyaları atlar, böylece bozuk kısayollar paketlemeyi durdurmaz.
@interface BSZipWriter : NSObject

// İlerleme bildirimi (arka plan thread'inde çağrılır). total, totalBytes ile verilen değerdir.
@property (nonatomic, copy) void (^progressHandler)(unsigned long long done, unsigned long long total);
@property (nonatomic) unsigned long long totalBytes;

- (instancetype)initWithPath:(NSString *)zipPath error:(NSString **)errorMessage;

// dir klasörünü (kendisi dahil) zipName adıyla ekler. Örn. zipName = @"Payload/Foo.app"
- (BOOL)addDirectory:(NSString *)dir as:(NSString *)zipName error:(NSString **)errorMessage;
// Tek bir dosyayı zipName adıyla ekler
- (BOOL)addFile:(NSString *)path as:(NSString *)zipName error:(NSString **)errorMessage;
// Bellekteki veriyi dosya olarak ekler
- (BOOL)addData:(NSData *)data as:(NSString *)zipName error:(NSString **)errorMessage;

// Merkezi dizini yazar ve dosyayı kapatır
- (BOOL)finish:(NSString **)errorMessage;
// Yarım kalan zip'i kapatıp siler
- (void)cancel;

@end

@interface BSZip : NSObject

// dir klasörünün içeriğini zipPath dosyasına yazar. Zip içindeki her yol rootName/ ile başlar.
+ (BOOL)zipDirectory:(NSString *)dir
              toFile:(NSString *)zipPath
            rootName:(NSString *)rootName
               error:(NSString **)errorMessage;

@end

#endif /* BSZIP_H */
