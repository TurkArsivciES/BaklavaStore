#ifndef BSICONLOADER_H
#define BSICONLOADER_H

@import UIKit;

// App Store arama sonuçlarının ve kurulu olmayan favorilerin simgelerini internetten yükler.
// Simgeler bellekte önbelleğe alınır.

// Önbellekte varsa simgeyi hemen döndürür, yoksa nil.
UIImage *BSCachedRemoteIcon(NSString *urlString);

// Simgeyi yükler; completion ana thread'de, başarısızsa nil ile çağrılır.
void BSLoadRemoteIcon(NSString *urlString, void (^completion)(UIImage *image));

// Cihazda kurulu uygulamanın simgesi (kurulu değilse nil)
UIImage *BSInstalledAppIcon(NSString *bundleId);

// Apple simge adresini istenen piksel boyutuna çevirir (ör. 512). Apple adresi değilse aynen döner.
NSString *BSArtworkURLWithSize(NSString *urlString, NSInteger pixels);

// Simge henüz yokken gösterilen boş simge
UIImage *BSPlaceholderIcon(void);

#endif /* BSICONLOADER_H */
