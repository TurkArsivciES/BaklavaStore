// BaklavaStore - Apple'ın gizli API'leri için bildirimler.
// Bu sınıflar çalışma anında NSClassFromString ile bulunur,
// bu yüzden gizli framework'lere link etmeye gerek yoktur.

#ifndef BSPRIVATE_H
#define BSPRIVATE_H

@import Foundation;

// StoreKitUI.framework (gizli)
@interface SKUIItemStateCenter : NSObject
+ (id)defaultCenter;
- (id)_newPurchasesWithItems:(id)items;
- (void)_performPurchases:(id)purchases hasBundlePurchase:(BOOL)bundlePurchase withClientContext:(id)context completionBlock:(id)block;
@end

@interface SKUIItem : NSObject
- (id)initWithLookupDictionary:(id)dictionary;
@end

@interface SKUIItemOffer : NSObject
- (id)initWithLookupDictionary:(id)dictionary;
@end

@interface SKUIClientContext : NSObject
+ (id)defaultContext;
@end

// CoreServices / MobileCoreServices (gizli kısım)
@interface LSApplicationProxy : NSObject
@property (nonatomic, readonly) NSString *localizedName;
@property (nonatomic, readonly) NSString *bundleIdentifier;
@property (nonatomic, readonly) NSURL *bundleURL;
@end

@interface LSApplicationWorkspace : NSObject
+ (id)defaultWorkspace;
- (void)enumerateApplicationsOfType:(NSUInteger)type block:(void (^)(LSApplicationProxy *proxy))block;
- (NSArray *)allInstalledApplications;
@end

#endif /* BSPRIVATE_H */
