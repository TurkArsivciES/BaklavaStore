#import <Foundation/Foundation.h>
#include "BSMachO.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// --- C ÇEKİRDEK BAŞLANGIÇ ---

static uint32_t bsm_le32(const uint8_t *p) { return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24); }
static uint32_t bsm_be32(const uint8_t *p) { return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | (uint32_t)p[3]; }
static uint64_t bsm_be64(const uint8_t *p) { return ((uint64_t)bsm_be32(p) << 32) | bsm_be32(p + 4); }

static uint32_t bsm_arch_flag(uint32_t cputype, uint32_t subtype)
{
	subtype &= 0x00FFFFFFu;
	if (cputype == 12) {                        // ARM (32 bit)
		if (subtype == 11) return BSArchARMv7s;
		if (subtype == 9) return BSArchARMv7;
		if (subtype == 6) return BSArchARMv6;
		return BSArchARMv7;                     // armv7f/armv7k vb.: yine 32-bit ARM
	}
	if (cputype == 0x0100000Cu) {               // ARM64
		return subtype == 2 ? BSArchARM64e : BSArchARM64;
	}
	return BSArchOther;
}

// Tek mimarili Mach-O: 1 = şifreli, 0 = şifresiz, -1 = okunamadı. Mimariyi *arch'a yazar.
static int bsm_slice(BSMachOReadFunc read, void *ctx, uint64_t offset, uint32_t *arch, uint32_t *minOS)
{
	uint8_t header[32];
	if (read(ctx, offset, header, 28) != 28) return -1;
	uint32_t magic = bsm_le32(header);
	size_t headerSize;
	if (magic == 0xFEEDFACFu) headerSize = 32;
	else if (magic == 0xFEEDFACEu) headerSize = 28;
	else return -1;
	if (arch) *arch = bsm_arch_flag(bsm_le32(header + 4), bsm_le32(header + 8));
	uint32_t ncmds = bsm_le32(header + 16);
	uint32_t sizeofcmds = bsm_le32(header + 20);
	if (sizeofcmds == 0 || sizeofcmds > 16 * 1024 * 1024) return -1;

	uint8_t *cmds = malloc(sizeofcmds);
	if (!cmds) return -1;
	if (read(ctx, offset + headerSize, cmds, sizeofcmds) != sizeofcmds) { free(cmds); return -1; }
	uint32_t pos = 0;
	int result = 0;
	for (uint32_t i = 0; i < ncmds && pos + 8 <= sizeofcmds; i++) {
		uint32_t cmd = bsm_le32(cmds + pos);
		uint32_t cmdsize = bsm_le32(cmds + pos + 4);
		if (cmdsize < 8 || pos + cmdsize > sizeofcmds) break;
		// LC_ENCRYPTION_INFO (0x21) / LC_ENCRYPTION_INFO_64 (0x2C): cryptid 16. baytta
		if ((cmd == 0x21 || cmd == 0x2C) && cmdsize >= 20 && bsm_le32(cmds + pos + 16) != 0) result = 1;
		// LC_BUILD_VERSION (0x32): platform 8., minos 12. baytta (2 = iOS, 7 = iOS simülatör, 6 = Mac Catalyst)
		if (minOS && cmd == 0x32 && cmdsize >= 16 && (bsm_le32(cmds + pos + 8) == 2)) *minOS = bsm_le32(cmds + pos + 12);
		// LC_VERSION_MIN_IPHONEOS (0x25): sürüm 8. baytta
		if (minOS && cmd == 0x25 && cmdsize >= 12 && !*minOS) *minOS = bsm_le32(cmds + pos + 8);
		pos += cmdsize;
	}
	free(cmds);
	return result;
}

BSMachOInfo BSMachOInspect(BSMachOReadFunc read, void *ctx)
{
	BSMachOInfo info = { 0, -1, 0 };
	uint8_t head[8];
	if (read(ctx, 0, head, 8) != 8) return info;
	uint32_t beMagic = bsm_be32(head);
	if (beMagic == 0xCAFEBABEu || beMagic == 0xCAFEBABFu) {
		// Çok mimarili (fat): mimariler başlıktan, şifreleme parçalardan okunur
		int is64 = beMagic == 0xCAFEBABFu;
		uint32_t nfat = bsm_be32(head + 4);
		size_t archSize = is64 ? 32 : 20;
		if (nfat == 0 || nfat > 32) return info;
		info.valid = 1;
		for (uint32_t i = 0; i < nfat; i++) {
			uint8_t a[32];
			if (read(ctx, 8 + (uint64_t)i * archSize, a, archSize) != archSize) break;
			info.archs |= bsm_arch_flag(bsm_be32(a), bsm_be32(a + 4));
			uint64_t off = is64 ? bsm_be64(a + 8) : bsm_be32(a + 8);
			uint32_t sliceArch = bsm_arch_flag(bsm_be32(a), bsm_be32(a + 4)), sliceMin = 0;
			int r = bsm_slice(read, ctx, off, NULL, &sliceMin);
			// Cihaz 64-bit parçayı çalıştırır: onun değeri önceliklidir
			if (sliceMin && (!info.minOS || (sliceArch & (BSArchARM64 | BSArchARM64e)))) info.minOS = sliceMin;
			if (r == 1) info.encrypted = 1;
			else if (r == 0 && info.encrypted != 1) info.encrypted = 0;
		}
	} else {
		uint32_t arch = 0, minOS = 0;
		int r = bsm_slice(read, ctx, 0, &arch, &minOS);
		uint32_t le = bsm_le32(head);
		if (le == 0xFEEDFACFu || le == 0xFEEDFACEu) {
			info.valid = 1;
			info.archs = arch;
			info.encrypted = r;
			info.minOS = minOS;
		}
	}
	return info;
}

static size_t bsm_file_read(void *ctx, uint64_t offset, void *buffer, size_t length)
{
	FILE *f = ctx;
	if (fseeko(f, (off_t)offset, SEEK_SET) != 0) return 0;
	return fread(buffer, 1, length, f);
}

BSMachOInfo BSMachOInspectFile(const char *path)
{
	BSMachOInfo info = { 0, -1, 0 };
	FILE *f = fopen(path, "rb");
	if (!f) return info;
	info = BSMachOInspect(bsm_file_read, f);
	fclose(f);
	return info;
}

void BSMachOVersionString(uint32_t v, char *buf, size_t len)
{
	uint32_t major = v >> 16, minor = (v >> 8) & 0xFF, patch = v & 0xFF;
	if (patch) snprintf(buf, len, "%u.%u.%u", major, minor, patch);
	else snprintf(buf, len, "%u.%u", major, minor);
}

// --- C ÇEKİRDEK BİTİŞ ---
