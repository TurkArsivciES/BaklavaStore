#ifndef BSIPALIBRARY_H
#define BSIPALIBRARY_H

@import Foundation;
#import "BSIPAExport.h"

// IPA Kütüphanesi: /var/mobile/Documents/BaklavaStore/IPAs klasöründeki IPA'lar.
// Bilgiler doğrudan IPA'nın içinden okunur (Info.plist, iTunesMetadata.plist, ana dosya),
// bu yüzden 1.2 ile dışa aktarılan ya da klasöre elle konan IPA'lar da listelenir.
// Okunan bilgiler ve ikonlar IPAs/.cache klasöründe önbelleğe alınır.

@interface BSIPAInfo : NSObject
// Dosya
@property (nonatomic, copy) NSString *path;
@property (nonatomic, copy) NSString *fileName;
@property (nonatomic) unsigned long long fileSize;
@property (nonatomic, strong) NSDate *fileDate;
@property (nonatomic) BOOL readable;              // IPA olarak okunabildi mi

// Uygulama (Info.plist)
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *bundleId;
@property (nonatomic, copy) NSString *version;
@property (nonatomic, copy) NSString *build;
@property (nonatomic, copy) NSString *minimumOS;
@property (nonatomic, copy) NSString *binaryMinimumOS;  // asıl dosyanın derlendiği en düşük iOS (Info.plist'ten bağımsız)
@property (nonatomic) uint32_t architectures;     // BSArch* bayrakları (BSMachO.h)
@property (nonatomic) BSEncryptionState encryption;

// App Store (iTunesMetadata.plist)
@property (nonatomic) BOOL hasStoreMetadata;
@property (nonatomic, copy) NSString *artistName;
@property (nonatomic, copy) NSString *genre;
@property (nonatomic, copy) NSString *releaseDate;
@property (nonatomic, copy) NSString *purchaseDate;
@property (nonatomic) long long itemId;           // App Store ID
@property (nonatomic) long long versionId;        // softwareVersionExternalIdentifier
// Apple'ın bu uygulama için verdiği tüm sürüm ID'leri (softwareVersionExternalIdentifiers), indirildiği ana kadar
@property (nonatomic, copy) NSArray<NSNumber *> *versionIds;
@property (nonatomic, copy) NSString *appleId;    // kişisel bilgi (temizlenmediyse)
@property (nonatomic) BOOL hasPersonalInfo;

// İkon (önbellekteki PNG yolu, yoksa nil)
@property (nonatomic, copy) NSString *iconPath;

// "arm64", "armv7 + arm64" gibi
- (NSString *)architectureDescription;
// 32 bit kod içeriyor mu
- (BOOL)contains32Bit;
@end

// Sürüm ID listesini (sayı ya da metin) NSNumber dizisine çevirir; boşsa nil
NSArray<NSNumber *> *BSVersionIdList(id value);

@interface BSIPALibrary : NSObject

+ (NSString *)directory;

// Tüm IPA'lar (arka planda çağır; ilk okumada IPA'ların içine bakıldığı için zaman alabilir)
+ (NSArray<BSIPAInfo *> *)allIPAs;

// Tek bir IPA'nın bilgileri
+ (BSIPAInfo *)infoForPath:(NSString *)path;

// IPA'yı ve önbellek kayıtlarını siler
+ (BOOL)deleteIPA:(BSIPAInfo *)info error:(NSString **)errorMessage;

@end

#endif /* BSIPALIBRARY_H */
