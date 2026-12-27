# BaklavaStore 🥮

<img src="icon.png" width="128">

🇬🇧 [English below](#english)

App Store uygulamalarının eski sürümlerini indirmeye yarayan, TrollStore ile kurulan iOS uygulaması.
Nyxian ile cihaz üzerinde derlenmek üzere Objective-C ile yazıldı. Arayüz Türkçe, İngilizce ve Endonezce; cihazın diline göre açılır.

## 📸 Ekran görüntüleri / Screenshots

<p align="center">
  <img src="screenshots/app-page.png" width="440" alt="Uygulama sayfası / App page">
  <img src="screenshots/version-list.png" width="440" alt="Sürüm listesi / Version list">
</p>
<p align="center">
  <img src="screenshots/version-detail.png" width="440" alt="Sürüm ayrıntıları / Version details">
  <img src="screenshots/info-edit.png" width="440" alt="Info.plist düzenleme / Edit Info.plist">
</p>
<p align="center">
  <img src="screenshots/settings.png" width="440" alt="Hesap ve ayarlar / Account & settings">
  <img src="screenshots/install-methods.png" width="440" alt="Kurulum yöntemleri / Install methods">
</p>

## 1.6'te yeni

- **AppSync Unified desteği:** Artık üç kurulum yöntemi var — **App Store**, **installd** ve **AppSync Unified**.
  AppSync, installd'nin imza kontrolünü aştığı için düzenlenmiş IPA'lar kurulabilir. Ayarlar'da varsayılan yöntemi seç;
  AppSync'in durumu (var/yok, respring gerekiyor mu) gösterilir. **Not:** AppSync imza kontrolünü aşar ama çekirdeğin
  açılıştaki kontrolünü aşmaz; eski imzalı ya da daha yeni iOS için derlenmiş bir uygulama kurulsa bile açılışta çökebilir.
- **Info.plist düzenleme:** Kütüphane'deki bir IPA'nın **minimum iOS**'unu, cihaz ailesini (iPhone/iPad), gereken
  özelliklerini ve görünen adını değiştir. Düzenlenen kopya `<ad>-edited.ipa` olarak kaydedilir ve yalnızca AppSync ile kurulur.
- **Derlendiği iOS:** Çalıştırılabilir dosyanın kendi minimum iOS'u (Info.plist'ten ayrı) okunur; cihazdan yüksekse
  "büyük ihtimalle açılmaz" diye uyarır. Info.plist'i düşürmek bu gerçeği değiştirmez.
- **Tek adımda sürüm düşürme:** Kurulu bir uygulamanın üstüne eski sürüm kurarken verileri otomatik yedekler;
  installd eskiyi reddederse sil → kur → geri yükle yapar. Ayarlar'dan kapatılabilir (varsayılan açık).
- **Uygulama sayfası:** App Store ekran görüntüleri, açıklama, desteklenen diller ve cihazlar.
- **Sürüm ayrıntılarında çok daha fazla bilgi:** App ID ve Bundle ID, kurulu sürümle karşılaştırma (düşürme/yükseltme),
  satın alınanlarda var mı, FairPlay şifreleme, derlendiği iOS, istenen gizlilik izinleri, kaydettiği/sorguladığı URL
  şemaları, arka plan modları, platform/derleyici, kategori, yönelimler ve daha fazlası. Eksik cihaz özelliği işaretlenir.
- **Hesap bölümü (Ayarlar):** Cihazdaki App Store oturumu — ad, Apple ID (gizlenebilir), hesabın mağazası, storefront
  kimliği ve cihaz kimliği. Giriş yaptırmaz, şifre istemez; sadece cihazın oturumunu okur.

## 1.5'te yeni

- **Yeni arayüz:** Alt sekmeler (Uygulamalar, Güncellemeler, Kütüphane, Ayarlar) ve App Store'a benzeyen **uygulama sayfası**
  (puan, yaş, kategori, boyut, sürümler, işlemler, yenilikler, bilgiler). Sayfadan uygulamayı App Store'da da açabilirsin.
- **Güncellemeler:** Eski sürümde kalan uygulamalar; son sürümün tarihi ve notuyla. Tek tek ya da hepsini güncelle,
  istemediğini yok say ya da başka bir sürüm seç.
- **Sürüm geçmişi:** Uygulamanın App Store'daki sürüm geçmişi, notları ve tarihleriyle. Sunucuda hâlâ duran sürümler
  sunucu tarihi ve İNDİR düğmesiyle eşleştirilir.
- **Kod imzası kontrolü:** Her sürümün kod imzası build ve tarihle birlikte otomatik okunur (IPA indirilmez, paketin sadece
  sonu okunur). iOS 15 ve sonrasında kurulamayan eski imzalı sürümler (`0xe8008029`) önceden gösterilir.
- **Sürüm ayrıntıları:** Uyumluluk (minimum iOS, mimari, cihaz ailesi, yetenekler), imza, Xcode/SDK, diller.
- **Sürüm listesi filtreleri:** Uyumluluk, mimari, yıl, favoriler ve sıralama. Tarihler saniyesiyle (`1 Ocak 2000 01:22:47`).
- **Değerlendirmeler ve yorumlar:** İstediğin ülkenin App Store'undaki puan ve yorumlar; yıldıza göre filtre, en yeni / en faydalı.
  Yıldız verme ve yorum yazma BaklavaStore'un içinden, cihazdaki Apple ID ile.
- **İlerleme BaklavaStore'da:** IPA indirme ve kurulum ekranı kaplamadan üstte bir kartta görünür; App Store kurulumu da takip edilir.
- **Satın Alınanlar:** App Store'dan kaldırılan uygulamalar için filtre.
- **Ayarlar:** Dil, App Store ülkesi, otomatik imza kontrolü, yedekler, günlük.
- Tarihler artık `1 Ocak 2000` biçiminde. Günlük dosyası `BaklavaStore-log.txt` oldu.

## Ne yapar?

- Cihazdaki kurulu uygulamaları listeler (arama + ikonlar).
- Bir uygulamaya dokununca App Store ID'sini bulur, sonra:
  - **Sürüm listesinden seç** (doğrudan iTunes'tan),
  - **Sürüm ID'sini elle gir**,
  - veya **en güncel sürümü indir**.
- App Store linki ya da uygulama ID'si girerek de indirebilirsin.
- **App Store'da arama:** Arama çubuğuna yazınca kurulu uygulamaların altında App Store sonuçları da çıkar.
  Cihazda kurulu olmayan bir uygulamanın da eski sürümünü indirebilirsin. Ücretli uygulamalar sadece
  satın alındıysa indirilebilir. Arama için giriş gerekmez; cihazın bölgesindeki mağaza kullanılır.
- **Favoriler:**
  - Bir uygulamayı sağa kaydır (ya da menüden **Favorilere ekle**) → ana ekranın üstündeki **Favoriler** bölümüne eklenir.
    Uygulama silinse bile favorilerden eski sürümünü indirebilirsin.
  - Sürüm listesinde bir sürümü sağa kaydır → **Favori Sürümler**'e eklenir. Oradan tek dokunuşla o sürümü indir.
  - IPA ayrıntılarından da bir sürümü favorilere ekleyebilirsin.
- **Sürüm listesi doğrudan iTunes'tan:** ipatool'un kullandığı istek (`volumeStoreDownloadProduct`), kendi girişi
  yapılmadan StoreServices `SSURLConnectionRequest` ile cihazın App Store servisine (itunesstored) yaptırılır.
  Hesap anahtarı, kbsync ve cihaz kimliği (appstored'un kaydettiği GUID) gerçek App Store servisinden gelir.
  Apple'ın cevabındaki `softwareVersionExternalIdentifiers` = uygulamanın **tüm** sürümleri. Üçüncü taraf sunucu kullanılmaz.
  Sadece bu Apple ID'nin sahip olduğu uygulamalarda çalışır. Her istek `Documents/BaklavaStore/BaklavaStore-log.txt`'ye yazılır.
- **Her sürümün bilgisi:** Sürüm numarası, build, ID, tarih ve boyut. ipatool'un `get-version-metadata` yöntemiyle
  her sürümün **kendi IPA'sındaki Info.plist** okunur (IPA indirilmez, sadece o dosya HTTP Range ile alınır).
  Tarih, Info.plist'in IPA içindeki tarihidir; okunamazsa paketin Last-Modified tarihi kullanılır. Satırlar ekranda göründükçe iTunes'a sorulur (aynı anda en fazla 2 istek) ve cihazda saklanır.
- **IPA olarak indir:** Bir sürümü seçince **Kur (App Store ile)** ya da **IPA olarak indir**. IPA, Apple'ın dosya
  sunucusundan indirilir; içine DRM bilgisi (`SC_Info/*.sinf`) ve `iTunesMetadata.plist` eklenip IPA Kütüphanesine
  kaydedilir. IPA şifrelidir: sadece bu Apple ID ile giriş yapılmış cihazlarda çalışır.
- **Satın Alınanlar:** Bu Apple ID ile daha önce indirdiğin uygulamaların listesi. App Store'un cihazdaki kendi
  kaydından (`storeUser.db`) okunur, Apple sunucusuna bağlanılmaz. Silinmiş bir uygulamayı bulup istediğin sürümünü indir.
  Liste eksikse App Store'da hesabın > **Satın Alınanlar** sayfasını bir kez açıp yenile.
- **Uygulama verilerini yedekle ve geri yükle** (Apps Manager benzeri):
  - Bir uygulamaya dokun → **Verileri yedekle**. Belgeler, ayarlar ve kayıtlar yedeklenir (önbellek hariç).
  - **Ayarlar → Yedekler** ekranından geri yükle, `.zip` olarak paylaş ya da sil.
  - Yedekler `/var/mobile/Documents/BaklavaStore/Backups` klasöründe durur; Filza ile de görülebilir.
  - Geri yüklemek için uygulamanın kurulu olması gerekir. Sürüm farklıysa uyarı gösterilir.
- **Kurulu uygulamayı IPA olarak dışa aktar:**
  - Bir uygulamaya dokun → **IPA olarak dışa aktar**. Apple sunucularıyla iletişim kurulmaz; IPA cihazdaki uygulamadan üretilir.
  - IPA'lar `/var/mobile/Documents/BaklavaStore/IPAs` klasörüne kaydedilir ve istenirse paylaşılabilir.
  - App Store uygulamaları FairPlay ile şifrelidir; dışa aktarılan IPA da şifreli kalır ve sadece uygulamayı indiren Apple ID ile çalışır.
  - **Kişisel bilgileri temizle** seçeneği, `iTunesMetadata.plist` içindeki Apple ID e-postanı ve adını siler.
- **IPA Kütüphanesi** (**Kütüphane** sekmesi):
  - Dışa aktarılan IPA'ları ikon, sürüm, boyut ve tarihle listeler; ara, sırala, sil.
  - Bir IPA'ya dokununca **ayrıntıları** gösterir: bundle ID, sürüm, minimum iOS, mimari (32/64 bit), şifreleme,
    geliştirici, kategori, App Store ID'si, **sürüm ID'si**, satın alma tarihi. Satıra uzun basınca kopyalanır.
  - Oradan **aynı sürümü App Store'dan tekrar indir**, IPA'yı paylaş (AirDrop dahil) ya da sil.
  - Klasöre elle koyduğun IPA'lar da listelenir.
- **Dil:** **Ayarlar → Dil**'den Türkçe, İngilizce, Endonezce ya da cihaz dili seçilebilir.

> 🔒 **Gizlilik notu:** Yedekleme özelliği için BaklavaStore'un tüm uygulama verilerine erişim izni vardır
> (TrollStore kurulumda bunu "unsandboxed" ve "Accessible Containers" uyarılarıyla gösterir).
> BaklavaStore verileri hiçbir yere göndermez; yedekler sadece cihazında,
> `/var/mobile/Documents/BaklavaStore/Backups` klasöründe tutulur. Kod açık kaynaktır, isteyen doğrulayabilir.
>
> Yedekler ve IPA'lar senin hesabına ait bilgiler ve satın alımlar içerebilir; sadece kendi cihazlarında kullan.


Apple ID girişi yoktur: indirme, cihazda App Store'a zaten giriş yapılmış hesapla yapılır.
Sadece o hesabın daha önce "satın aldığı" (ücretsiz dahil) uygulamaların eski sürümleri inebilir.

## Sık sorulan sorular (SSS)

**Bir sürüm neden "iOS 15+ kuramaz" / "eski imza" (`0xe8008029`) diyor?**
iOS 15'ten beri sistem yalnızca kod imzası yeni biçimde olan uygulamaları kurar (CodeDirectory 20400 ya da sonrası,
DER yetkilerle). Eski App Store sürümleri (yaklaşık 2018 öncesi) Apple'ın o zaman verdiği imzayı taşır. BaklavaStore
bunu her sürüm için önceden okuyup gösterir; bu sürümler iOS 15 ve sonrasında ne doğrudan ne de App Store yoluyla kurulur.

**AppSync Unified ne işe yarar, ne yapamaz?**
AppSync, installd'nin **imza kontrolünü** aşar; böylece düzenlenmiş ya da yeniden imzalanmış IPA'lar kurulabilir. Ama
çekirdeğin **açılış anındaki** kontrolünü aşmaz. Yani eski kod imzalı bir sürüm AppSync ile kurulsa bile açılışta
çökebilir. AppSync asıl işe, Info.plist'i düzenlenmiş IPA'ları kurarken yarar.

**Info.plist'i düzenleyip minimum iOS'u düşürürsem eski uygulama açılır mı?**
Her zaman değil. Info.plist'teki minimum iOS yalnızca bir etikettir. Çalıştırılabilir dosyanın kendi derlendiği iOS'u
daha yüksekse ya da imzası eskiyse, etiketi düşürmek açılışı sağlamaz. BaklavaStore "Derlendiği iOS" satırında bunu
gösterir ve gerekiyorsa uyarır.

**Güvenli sürüm düşürme nedir?**
Kurulu bir uygulamanın üstüne eski bir sürüm kurarken BaklavaStore önce uygulamanın verisini yedekler. installd eski
sürümü doğrudan kabul ederse veriler yerinde kalır; kabul etmezse uygulamayı silip eski sürümü kurar ve veriyi geri
yükler. Yedek her durumda Yedekler'de saklanır. Ayarlar'dan kapatılabilir.

**Satın alınanlar listesi neden eksik, silinmiş uygulamalar neden inmiyor?**
Liste cihazın kendi App Store kaydından (`storeUser.db`) okunur; bu tam liste olmayabilir. App Store'un canlı listesi
daha dolu olabilir ama BaklavaStore buraya üçüncü taraf sunucu eklemez. Ayrıca Apple, bir uygulama App Store'dan
tamamen kaldırıldığında onu satın alma geçmişinden de düşürür; böyle uygulamalar bazı araçlarla indirilemeyebilir.

**ipatool gibi araçlar çalışmazken BaklavaStore neden çalışıyor?**
Apple, iTunes API'sine cihaz doğrulaması (SEP tabanlı device attestation) ekledi; bu, kendi kimliğini üreten
(bilgisayarda ya da anisette ile çalışan) araçları etkiledi. BaklavaStore ise **cihazın kendi App Store oturumunu**
kullanır, kimlik uydurmaz; o yüzden bu değişiklikten etkilenmedi.

**Eski/şifreli bir IPA'yı neden yeniden imzalayamıyorum?**
App Store uygulamaları FairPlay ile şifrelidir ve yalnızca indiren Apple ID ile çalışır. Şifreli bir ikili dosya
yeniden imzalanamaz (imza, şifresi çözülmüş içeriğe göre hesaplanır). Genel olarak, bir uygulamanın şifresi ancak o
uygulama gerçek bir cihazda çalışırken, belleğe açılmış hali alınarak çözülebilir; bu yalnızca **kendi sahip olduğun
uygulamalar** için ve **kişisel kullanım** için anlamlıdır. **BaklavaStore şifre çözme yapmaz**; başka sitelerden IPA
getirmez ve yalnızca Apple'dan, kendi hesabından indirir. Eski imzalı bir sürümü açmanın en temiz yolu, onu
çalıştırabilen eski bir iOS'lu cihazdır.

## Dosyalar

| Dosya | Görevi |
|---|---|
| `Main.m`, `AppDelegate.*`, `SceneDelegate.*` | Uygulama başlangıcı |
| `BSRootViewController.*` | Ana ekran: indirme butonu, kurulu uygulamalar, uygulama işlemleri |
| `BSTabBarController.*` | Alt sekmeler |
| `BSAppPageViewController.*` | Uygulama sayfası |
| `BSUpdates.*`, `BSUpdatesViewController.*` | Güncellemeler |
| `BSSettingsViewController.*` | Ayarlar |
| `BSVersionDetailViewController.*` | Sürüm ayrıntıları |
| `BSVersionHistoryViewController.*`, `BSAppStoreHistory.*` | App Store sürüm geçmişi |
| `BSReviews.*`, `BSReviewsViewController.*`, `BSWriteReviewViewController.*` | Değerlendirmeler, yorumlar, yorum yazma |
| `BSCodeSign.*` | Kod imzası okuma (sürümün paketinden, indirmeden) |
| `BSCompat.*` | Sürümün cihazla uyumluluğu |
| `BSActivityBanner.*`, `BSInstallWatcher.*` | Üstteki ilerleme kartı, kurulum takibi |
| `BSInstaller.*`, `BSAppManager.*`, `BSDownloadLink.*` | IPA kurulumu (installd), uygulama aç/sil, indirme bağlantıları |
| `BSVersionPickerViewController.*` | Sürüm seçme ekranı (favori sürümler dahil) |
| `BSFavorites.*` | Favori uygulamalar ve favori sürümler |
| `BSFavoriteVersionsViewController.*` | Favori sürümler ekranı |
| `BSIconLoader.*` | App Store simgelerini yükleme ve önbellek |
| `BSiTunesVersions.*` | iTunes'tan sürüm listesi ve sürüm bilgileri (cihazın App Store hesabıyla) |
| `BSIPADownloader.*` | Seçilen sürümü IPA olarak indirme |
| `BSRemoteZip.*` | Uzaktaki IPA'dan sadece Info.plist'i okuma (zip dizini çözümleme) |
| `BSZipAppend.*` | Zip dosyasının sonuna dosya ekleme (sinf, iTunesMetadata) |
| `BSPurchases.*` | Satın alınan uygulamaları cihazdaki App Store veritabanından okuma |
| `BSPurchasesViewController.*` | Satın Alınanlar ekranı |
| `BSStore.*` | App Store araması, sürüm listesi, indirme isteği |
| `BSBackup.*` | Uygulama verilerini yedekleme ve geri yükleme |
| `BSBackupsViewController.*` | Yedekler ekranı |
| `BSIPAExport.*` | Kurulu uygulamayı IPA olarak dışa aktarma, şifreleme kontrolü |
| `BSZip.*` | Zip oluşturucu (yedek paylaşma ve IPA için, ZIP64 destekli) |
| `BSZipReader.*` | Zip okuyucu (IPA'ların içine bakmak için; deflate ve ZIP64 destekli) |
| `BSMachO.*` | Çalıştırılabilir dosyadan mimari ve şifreleme bilgisi |
| `BSIPALibrary.*` | IPA Kütüphanesi: IPA'ları tarama, bilgileri okuma, önbellek |
| `BSLibraryViewController.*` | Kütüphane ekranı |
| `BSIPADetailViewController.*` | IPA ayrıntıları ekranı |
| `BSAppSync.*` | AppSync Unified durumu, respring |
| `BSIPAEditor.*`, `BSIPAEditViewController.*` | IPA'nın Info.plist'ini düzenleme ve düzenlenmiş kopya |
| `BSAccount.*` | Cihazdaki App Store oturumunu okuma (ad, Apple ID, mağaza, GUID) |
| `BSScreenshotStrip.*` | Uygulama sayfasındaki ekran görüntüsü şeridi ve tam ekran görüntüleyici |
| `BSLocalization.*` | Çok dil desteği |
| `UIViewController+BSAlerts.*` | Ortak uyarı pencereleri |
| `BSPrivate.h` | Gizli Apple API bildirimleri (StoreKitUI, LSApplicationWorkspace) |
| `entitlements.plist` | TrollStore için gereken izinler |
| `package.sh` | ldid ile imzalayıp `.tipa` yapan betik (alternatif) |
| `Config/` | Nyxian proje ayarları |
| `Resources/` | Uygulama ikonları ve dil dosyaları (uygulamanın içine kopyalanır) |

### Çeviri yapmak
Koddaki metinler İngilizcedir; diğer diller `Resources/Localizable-<dil>.strings` dosyalarındadır.
Yeni bir dil eklemek için `Localizable-tr.strings` dosyasını örneğin `Localizable-de.strings` (Almanca) adıyla kopyala
ve tırnak içindeki sağ tarafları çevir. Kod bilmek gerekmez; `%@`, `%lu` gibi işaretleri olduğu gibi bırak.

Gizli framework'lere **link edilmez**; `StoreKitUI` çalışma anında `dlopen` ile yüklenir.
Bu yüzden Nyxian'da ek linker ayarı gerekmez.

## Hızlı kurulum

### TrollStore / TrollStore Lite
[Releases](../../releases) sayfasından `BaklavaStore.tipa` dosyasını indir ve TrollStore ile kur.

### Jailbreak (Sileo / Zebra)
Paket yöneticine şu kaynağı ekle:

```
https://turkarsivcies.github.io/repo/
```

Ardından **BaklavaStore**'u ara ve kur. Rootless (Dopamine, palera1n) ve rootful jailbreak'ler desteklenir; paket yöneticin uygun olanı kendisi seçer.
İstersen `.deb` dosyalarını [Releases](../../releases) sayfasından indirip Filza ile de kurabilirsin:
- `iphoneos-arm64` → rootless
- `iphoneos-arm` → rootful

> TrollStore sürümüyle jailbreak sürümünü aynı anda kurma; ikisi aynı uygulamadır.

## Kendin derlemek (bilgisayarsız)

### 1. Derleme — Nyxian
1. Bu depoyu zip olarak indir (Code → Download ZIP) ya da proje klasörünü zip'le.
2. Nyxian → Projects → **içe aktar** düğmesi → zip'i seç.
3. Projeyi aç → **⋯ → Export**. Çıkan `.ipa`'yı TrollStore olan cihaza gönder.

> Nyxian'ın bağlayıcısındaki bir hata yüzünden `Config/Project.plist` içindeki `NXLinkerFlags`'te
> `-headerpad_max_install_names` bulunur; silme (yoksa "unknown argument" / "must specify -arch" hatası çıkabilir).

### 2. İmzalama — NewTerm (jailbreak + `ldid`)
Nyxian, Apple'ın özel izinlerini (entitlements) ekleyemez; bunu `ldid` yapar.
`.ipa`'yı `/var/mobile/Documents/BaklavaStore.ipa` olarak koy, `entitlements.plist`'i de aynı klasöre kopyala, sonra:

```sh
rm -rf /var/mobile/bs && mkdir /var/mobile/bs && cd /var/mobile/bs
unzip -q /var/mobile/Documents/BaklavaStore.ipa
ldid -S/var/mobile/Documents/entitlements.plist Payload/BaklavaStore.app/BaklavaStore
zip -qr /var/mobile/Documents/BaklavaStore.tipa Payload && echo TAMAM
```

> Not: Filza ile açılan klasörler root'a ait olabilir ve `ldid` yazamaz (`_assert(): open()` hatası).
> Bu yüzden işlemi `mobile` kullanıcısına ait `/var/mobile/bs` klasöründe yapıyoruz.

### 3. Kurulum
`BaklavaStore.tipa` → Filza'da Paylaş → **TrollStore Lite** → Install.

## Bilinen sınırlamalar

- Sürüm listesi sadece bu Apple ID'nin sahip olduğu (daha önce indirdiği/satın aldığı) uygulamalarda gelir.
  Diğerlerinde en güncel sürümü indir ya da sürüm ID'sini elle gir.
- Uygulama zaten kuruluysa, eski sürümü indirmeden önce silmen gerekebilir.
- Eski kod imzalı sürümler (yaklaşık 2018 öncesi) iOS 15 ve sonrasında kurulamaz (`0xe8008029`); BaklavaStore bunu önceden gösterir.
- Tam satın alma geçmişi Apple ID girişi gerektirir; BaklavaStore giriş yapmaz, cihazdaki kaydı gösterir.

## Sürüm geçmişi

- **1.6:** AppSync Unified desteği ve üç kurulum yöntemi (App Store, installd, AppSync). IPA'nın Info.plist'ini düzenleme (minimum iOS, cihaz ailesi, özellikler, ad) ve düzenlenmiş kopya. "Derlendiği iOS" (binary'nin kendi minimumu) ve uyarı. Tek adımda sürüm düşürme (yedekle → kur → gerekirse sil, kur, geri yükle). Uygulama sayfasında ekran görüntüleri, açıklama, diller ve cihazlar. Sürüm ayrıntılarında çok daha fazla bilgi (App/Bundle ID, kurulu sürüm karşılaştırması, FairPlay şifreleme, izinler, URL şemaları, platform/derleyici, derlendiği iOS…). Ayarlar'da Hesap bölümü (cihazdaki App Store oturumu). SSS bölümü.
- **1.5:** Yeni arayüz (sekmeler, uygulama sayfası, ayarlar). Güncellemeler. App Store sürüm geçmişi (notlar ve tarihler). Kod imzası kontrolü ve eski imza uyarısı. Sürüm ayrıntıları ve filtreler. Değerlendirmeler ve yorumlar (her ülkeden; yıldız verme ve yorum yazma). İlerleme kartı ve kurulum takibi. Satın Alınanlar'da kaldırılanlar filtresi. Endonezce (teşekkürler @gasanmaunduh). Tarih biçimi `1 Ocak 2000`.
- **1.4.1:** Hata düzeltmeleri. Kurulum isteğine App Store'un verdiği cevap artık okunuyor; hata varsa gerçek hata gösteriliyor ve günlüğe yazılıyor. Eski uygulamaların (CFBundleShortVersionString olmayan, ör. 32-bit dönemi) sürüm numaraları artık okunuyor; "son N bayt" isteğini desteklemeyen sunucular ve farklı düzendeki eski paketler için yedek yollar eklendi. "Bilinmeyen sürüm" satırları nedenini gösteriyor; aşağı çekince ya da "Tekrar dene" ile yeniden sorulabiliyor. Bir sürüm IPA olarak indirilince bilgisi paketten öğrenilip listeye yazılıyor. IPA indirmede yer kontrolü. Günlük dosyası dolunca son kayıtlar korunuyor.
- **1.4:** App Store'da arama. Favori uygulamalar ve favori sürümler. Sürüm listesi doğrudan iTunes'tan (build, ID, yükleme tarihi, boyut). Seçilen sürümü IPA olarak indirme. Satın Alınanlar listesi.
- **1.3:** IPA Kütüphanesi ve IPA ayrıntıları (metadata). İngilizce dil desteği.
- **1.2:** Uygulama verilerini yedekleme, geri yükleme ve zip olarak paylaşma. Kurulu uygulamayı IPA olarak dışa aktarma.
- **1.1:** Jailbreak için `.deb` desteği ve Sileo/Zebra deposu (`https://turkarsivcies.github.io/repo/`).
- **1.0:** İlk sürüm. App Store uygulamalarının eski sürümlerini indirme.

## Lisans ve teşekkür

GPL-3.0. İndirme yöntemi [MuffinStore](https://github.com/mineek/MuffinStore) (Mineek) projesinden alınmıştır.

---

## English

BaklavaStore is an iOS app for TrollStore and jailbroken devices that downloads **older versions of App Store apps**.
It is written in Objective-C and built entirely on-device with Nyxian. The UI is available in English, Turkish and Indonesian.

**New in 1.6**
- 📥 **AppSync Unified support** and three install methods — App Store, installd and AppSync Unified. AppSync skips
  installd's signature check, so edited IPAs can be installed. (It doesn't bypass the kernel's launch-time check, so
  old-signature or too-new apps may still crash on launch.)
- ✏️ **Edit an IPA's Info.plist** (minimum iOS, device family, required capabilities, display name); the edited copy
  installs with AppSync only.
- 🏗️ **Built for iOS**: the executable's own minimum (apart from Info.plist), with a warning when it's higher than this device.
- ⤵️ **One-tap downgrade**: backs up app data first, then if installd refuses the older build it deletes, installs and restores.
- 🖼️ **App page**: App Store screenshots, description, supported languages and devices.
- 🔬 **Much richer version details**: App/Bundle ID, installed-version comparison, FairPlay encryption, built-for iOS,
  requested privacy permissions, URL schemes, background modes, platform/compiler, and more. Missing device capabilities are flagged.
- 👤 **Account section (Settings)**: the device's App Store session — name, Apple ID (maskable), storefront and device ID. No login.

**New in 1.5**
- 🧭 New UI: tabs (Apps, Updates, Library, Settings) and an App Store-like **app page**.
- 🔄 **Updates** for apps you keep on older versions, with the latest version's date and notes.
- 📜 **Version history** from the App Store with notes and dates, matched to the versions still on Apple's server.
- ✍️ **Code signature check** for every version, read from the end of the package (no full download); old-signature
  versions that iOS 15+ refuses (`0xe8008029`) are flagged in advance.
- 🔎 Version **details** (compatibility, signature, Xcode/SDK, languages) and **filters** (compatibility, architecture, year, favorites, sort).
- ⭐ **Ratings & reviews** from any country's App Store; give stars and write reviews from inside BaklavaStore.
- 📶 Downloads and installs show progress in a small banner at the top.

**Features**
- ⏪ **Download older versions** of App Store apps: pick from a version list, enter a version ID manually, or get the latest version.
- 💾 **Back up & restore app data**: keep your saves and settings when you downgrade. Backups can be shared as `.zip`.
- 📦 **Export installed apps as IPA**: done fully on-device, no communication with Apple servers.
  An optional mode removes your Apple ID email and name from `iTunesMetadata.plist`.
- 📚 **IPA Library**: browse your exported IPAs and view their details (bundle ID, minimum iOS, architecture,
  encryption, App Store ID, version ID…). Re-download the same version from the App Store, share (AirDrop) or delete.
- 🔍 **App Store search**: find apps that aren't installed and download any of their versions.
- ⭐ **Favorites**: pin apps and specific versions, then download them again with one tap.
- 📅 **Full version list straight from iTunes** (no third-party server, no login): version, build, ID, upload date and size.
- 📦 **Download any version as IPA** (encrypted, works with your Apple ID), saved to the IPA Library.
- 🛍️ **Purchased Apps**: read from the App Store's own records on the device (no Apple server login), so you can
  find apps you deleted and download any version of them.
- 🌐 **Languages**: English, Turkish and Indonesian (thanks @gasanmaunduh). Choose in Settings or follow the device language.

**Notes**
- Downloads use the Apple ID already signed in to the App Store on your device; there is no login inside the app.
  Only apps your account has "purchased" (including free ones) can be downloaded.
- App Store apps are FairPlay encrypted, so exported IPAs only work with the Apple ID that downloaded them.
- Backups and IPAs may contain your account data and purchases. Use them only on your own devices.
- Requires iOS 15 or later.

**FAQ**
- *Why does a version say "old signature" (`0xe8008029`)?* Since iOS 15 the system only installs apps whose code
  signature is in the new format (CodeDirectory 20400+ with DER entitlements). Pre-2018 App Store builds keep Apple's
  old signature, so iOS 15+ refuses them — directly and via the App Store. BaklavaStore flags this in advance.
- *What does AppSync Unified do?* It skips installd's signature check (useful for installing edited IPAs), but not the
  kernel's launch-time check — an old-signature or too-new build may still crash on launch.
- *Does lowering the minimum iOS in Info.plist make an old app run?* Not always. The Info.plist minimum is just a label;
  if the executable itself was built for a newer iOS, or its signature is old, it still won't open. "Built for iOS" shows this.
- *Why is the Purchased list incomplete / why won't removed apps download?* The list is read from the device's own App
  Store records, which can be partial, and Apple drops fully removed apps from purchase history. BaklavaStore never adds a third-party server.
- *Why does BaklavaStore keep working when tools like ipatool broke?* Apple added SEP-based device attestation to the
  iTunes API, which affected tools that forge a device identity. BaklavaStore uses the device's own App Store session, so it wasn't affected.
- *Why can't an old/encrypted IPA be re-signed?* App Store apps are FairPlay-encrypted and only run with the Apple ID
  that downloaded them; a signature is computed over decrypted content. In general, an app can only be decrypted by
  running it on a real device and capturing it from memory — and only for apps **you own**, for **personal use**.
  BaklavaStore does **not** decrypt and never fetches IPAs from other sites. The cleanest way to run an old-signature
  build is a device on an older iOS that can still run it.

**Install**
- TrollStore: download `BaklavaStore.tipa` from [Releases](../../releases).
- Jailbreak (rootless & rootful): add `https://turkarsivcies.github.io/repo/` to Sileo or Zebra.

**Translations**: copy `Resources/Localizable-tr.strings` to `Localizable-<language code>.strings`
and translate the right-hand side of each line. Pull requests are welcome!

License: GPL-3.0. The download method comes from [MuffinStore](https://github.com/mineek/MuffinStore) by Mineek.
