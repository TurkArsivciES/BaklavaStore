# BaklavaStore 🥮

<img src="Resources/icon.png" width="128">

App Store uygulamalarının eski sürümlerini indirmeye yarayan, TrollStore ile kurulan iOS uygulaması.
Nyxian ile cihaz üzerinde derlenmek üzere Objective-C ile yazıldı.

## Ne yapar?

- Cihazdaki kurulu uygulamaları listeler (arama + ikonlar).
- Bir uygulamaya dokununca App Store ID'sini bulur, sonra:
  - **Sürüm listesinden seç** (sürüm geçmişi sunucusundan),
  - **Sürüm ID'sini elle gir**,
  - veya **en güncel sürümü indir**.
- App Store linki ya da uygulama ID'si girerek de indirebilirsin.

Apple ID girişi yoktur: indirme, cihazda App Store'a zaten giriş yapılmış hesapla yapılır.
Sadece o hesabın daha önce "satın aldığı" (ücretsiz dahil) uygulamaların eski sürümleri inebilir.

## Dosyalar

| Dosya | Görevi |
|---|---|
| `Main.m`, `AppDelegate.*`, `SceneDelegate.*` | Uygulama başlangıcı |
| `BSRootViewController.*` | Ana ekran: indirme butonu + kurulu uygulamalar |
| `BSVersionPickerViewController.*` | Sürüm seçme ekranı |
| `BSStore.*` | App Store araması, sürüm listesi, indirme isteği |
| `BSPrivate.h` | Gizli Apple API bildirimleri (StoreKitUI, LSApplicationWorkspace) |
| `entitlements.plist` | TrollStore için gereken izinler |
| `package.sh` | ldid ile imzalayıp `.tipa` yapan betik (alternatif) |
| `Config/` | Nyxian proje ayarları |
| `Resources/` | Uygulama ikonları (uygulamanın içine kopyalanır) |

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

- Sürüm listesi üçüncü taraf bir sunucudan gelir (`apis.bilin.eu.org`); kapalıysa elle ID gir.
- Uygulama zaten kuruluysa, eski sürümü indirmeden önce silmen gerekebilir.
- İndirme isteği gönderildikten sonra ilerleme ana ekranda görünür; uygulama içinde takip edilmez.

## Lisans ve teşekkür

GPL-3.0. İndirme yöntemi [MuffinStore](https://github.com/mineek/MuffinStore) (Mineek) projesinden alınmıştır.
