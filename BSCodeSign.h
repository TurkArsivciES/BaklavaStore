#ifndef BSCODESIGN_H
#define BSCODESIGN_H

#include <stdint.h>
#include <stddef.h>

// Çalıştırılabilir dosyanın kod imzasını okur (iOS 15+ "code signature version is no longer supported" kontrolü).
//
// Apple'ın kuralı ("Using the latest code signature format"):
//   1. CodeDirectory sürümü en az 0x20400 olmalı (codesign -dv çıktısındaki "CodeDirectory v=20400").
//   2. İmzada yetki (entitlements, slot 5) varsa DER biçimli kopyası da (slot 7) bulunmalı.
// Biri eksikse iOS 15 ve sonrası kurulumu 0xe8008029 ile reddeder.
//
// İmza her mimari diliminin sonunda durur. Dosya baştan sona akış hâlinde verilir (sıkıştırılmış
// IPA'dan açılırken parça parça); tarayıcı sadece gereken başlıkları ve imza bölümlerini saklar.
// Saf C (Linux'ta test edilebilir).

typedef struct {
	uint32_t cdVersion;      // seçilen dilimdeki en güçlü özetli CodeDirectory'nin sürümü (ör. 0x20400)
	int hasEntitlements;     // slot 5: XML yetkiler var
	int hasDEREntitlements;  // slot 7: DER yetkiler var
	uint32_t cputype;        // seçilen dilim (arm64e > arm64 > ilk dilim)
	uint32_t cpusubtype;
	int sliceCount;
} BSCodeSignInfo;

typedef struct BSCSScanner BSCSScanner;

BSCSScanner *BSCSScannerCreate(void);
void BSCSScannerFree(BSCSScanner *scanner);

// Dosyanın sıradaki baytları (baştan itibaren, boşluksuz).
void BSCSScannerFeed(BSCSScanner *scanner, const uint8_t *data, size_t length);

// Gereken her şey toplandıysa 1 (akışın geri kalanına gerek yok).
int BSCSScannerFinished(const BSCSScanner *scanner);

// 0: imza okundu, -1: Mach-O değil ya da imza bulunamadı/eksik.
int BSCSScannerResult(const BSCSScanner *scanner, BSCodeSignInfo *out);

// --- Hızlı yollar (dosyanın tamamını indirmeden) ---

typedef struct { uint64_t offset, size; uint32_t cputype, cpusubtype; } BSCSSliceInfo;

// Dosyanın başından dilimleri çıkarır (fat ya da tek mimari; tek mimaride size = 0). Dilim sayısı ya da -1.
int BSCodeSignParseHead(const uint8_t *prefix, size_t length, BSCSSliceInfo *slices, int max);
// iOS'un yükleyeceği dilimin sırası (arm64e > arm64 > ilk), yoksa -1.
int BSCodeSignPreferredSlice(const BSCSSliceInfo *slices, int count);
// Dilimin Mach-O başlığından LC_CODE_SIGNATURE (dilime göre konum ve boyut). 0: bulundu.
int BSCodeSignFindSignature(const uint8_t *header, size_t length, uint32_t *dataoff, uint32_t *datasize);
// İmza süper bloğunu çözer. 0: tamam.
int BSCodeSignParseBlob(const uint8_t *blob, size_t length, BSCodeSignInfo *out);
// Dosyanın açılmış son kısmında (iki farklı doldurmayla açılmış a ve b) sondaki imzayı bulur ve çözer.
// 0: tamam, -1: imza bu kısımda yok (daha uzun bir son kısım gerekli), -2: imza bilinmeyen veriye dayanıyor.
int BSCodeSignFromTail(const uint8_t *a, const uint8_t *b, size_t length, BSCodeSignInfo *out);

// 1: iOS 15+ kurabilir, 0: eski imza (kuramaz).
int BSCodeSignIsModern(const BSCodeSignInfo *info);

#endif /* BSCODESIGN_H */
