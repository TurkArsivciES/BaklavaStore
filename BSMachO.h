#ifndef BSMACHO_H
#define BSMACHO_H

#include <stdint.h>
#include <stddef.h>

// Mach-O (çalıştırılabilir dosya) başlığını okuyup mimarileri ve FairPlay şifrelemesini bulur.
// Veri bir okuma fonksiyonu üzerinden gelir; böylece hem normal dosyada hem de IPA'nın içinde çalışır.

// Okuma fonksiyonu: offset'ten len bayt okur, okunan bayt sayısını döner.
typedef size_t (*BSMachOReadFunc)(void *context, uint64_t offset, void *buffer, size_t length);

enum {
	BSArchARMv7   = 1 << 0,
	BSArchARMv7s  = 1 << 1,
	BSArchARM64   = 1 << 2,
	BSArchARM64e  = 1 << 3,
	BSArchOther   = 1 << 4,
	BSArchARMv6   = 1 << 5,   // 2010 öncesi (iPhone 3G dönemi) 32-bit uygulamalar
};

typedef struct {
	uint32_t archs;       // BSArch* bayrakları
	int encrypted;        // 1 = şifreli, 0 = şifresiz, -1 = anlaşılamadı
	int valid;            // Mach-O olarak tanındı mı
	uint32_t minOS;       // derlendiği en düşük iOS (LC_BUILD_VERSION / LC_VERSION_MIN_IPHONEOS), 0xXXXXYYZZ; 0 = yok
} BSMachOInfo;

// 0xXXXXYYZZ → "18.0" / "16.4.1" (buf en az 16 bayt)
void BSMachOVersionString(uint32_t v, char *buf, size_t len);

BSMachOInfo BSMachOInspect(BSMachOReadFunc read, void *context);

// Normal bir dosyayı inceler
BSMachOInfo BSMachOInspectFile(const char *path);

// 32-bit ARM mimarilerinin hepsi
#define BSArch32BitMask (BSArchARMv6 | BSArchARMv7 | BSArchARMv7s)

#endif /* BSMACHO_H */
