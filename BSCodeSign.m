#include "BSCodeSign.h"
#include <stdlib.h>
#include <string.h>

// Saf C: Objective-C kullanılmaz (Linux'ta test edilebilmesi için).

#define BSCS_MAX_SLICES 8
#define BSCS_HEAD_CAP 4096                     // fat başlığı için
#define BSCS_HEADER_CAP (256u * 1024)          // bir dilimin Mach-O başlığı + yükleme komutları
#define BSCS_SIG_CAP (16u * 1024 * 1024)       // imza bölümü üst sınırı

#define BSCS_CPU_ARM64 0x0100000cu
#define BSCS_LC_CODE_SIGNATURE 0x1du

enum { BSCSSigUnknown = 0, BSCSSigCapturing, BSCSSigDone, BSCSSigNone };

typedef struct {
	uint64_t offset;
	uint64_t size;            // UINT64_MAX: bilinmiyor (tek mimarili dosya)
	uint32_t cputype, cpusubtype;
	uint8_t *header;
	size_t headerLength, headerWanted;
	int headerParsed;
	uint64_t sigOffset;       // dosyadaki mutlak konum
	uint32_t sigLength;
	uint8_t *sig;
	size_t sigHave;
	int sigState;
} BSCSSlice;

struct BSCSScanner {
	uint64_t position;
	uint8_t head[BSCS_HEAD_CAP];
	size_t headLength;
	int headParsed;           // 0: henüz, 1: çözüldü, -1: Mach-O değil
	BSCSSlice slices[BSCS_MAX_SLICES];
	int sliceCount;
};

static uint32_t be32(const uint8_t *p) { return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) | ((uint32_t)p[2] << 8) | p[3]; }
static uint64_t be64(const uint8_t *p) { return ((uint64_t)be32(p) << 32) | be32(p + 4); }
static uint32_t le32(const uint8_t *p) { return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24); }

BSCSScanner *BSCSScannerCreate(void)
{
	return calloc(1, sizeof(BSCSScanner));
}

void BSCSScannerFree(BSCSScanner *s)
{
	if (!s) return;
	for (int i = 0; i < s->sliceCount; i++) { free(s->slices[i].header); free(s->slices[i].sig); }
	free(s);
}

// Fat başlığını ya da tek mimarili Mach-O'yu tanır. Daha fazla bayt gerekiyorsa 0 döner.
static int parseHead(BSCSScanner *s)
{
	if (s->headLength < 8) return 0;
	uint32_t magic = be32(s->head);
	if (magic == 0xcafebabeu || magic == 0xcafebabfu) {
		uint32_t count = be32(s->head + 4);
		size_t entrySize = magic == 0xcafebabeu ? 20 : 32;
		if (count == 0 || count > BSCS_MAX_SLICES) return -1;
		if (s->headLength < 8 + count * entrySize) return s->headLength >= BSCS_HEAD_CAP ? -1 : 0;
		for (uint32_t i = 0; i < count; i++) {
			const uint8_t *e = s->head + 8 + i * entrySize;
			BSCSSlice *slice = &s->slices[s->sliceCount++];
			slice->cputype = be32(e);
			slice->cpusubtype = be32(e + 4);
			slice->offset = entrySize == 20 ? be32(e + 8) : be64(e + 8);
			slice->size = entrySize == 20 ? be32(e + 12) : be64(e + 16);
		}
		return 1;
	}
	uint32_t m = le32(s->head);
	if (m == 0xfeedfaceu || m == 0xfeedfacfu) {
		BSCSSlice *slice = &s->slices[s->sliceCount++];
		slice->offset = 0;
		slice->size = UINT64_MAX;
		slice->cputype = le32(s->head + 4);
		slice->cpusubtype = le32(s->head + 8);
		return 1;
	}
	return -1;
}

// [start, start+length) penceresinin bu parçaya düşen kısmını hedefe kopyalar. Kopyalanan bayt sayısını döner.
static size_t copyWindow(uint64_t start, uint64_t length, size_t already, uint8_t *dest,
                         uint64_t chunkStart, const uint8_t *chunk, size_t chunkLength)
{
	uint64_t want = start + already;           // pencerede sıradaki bayt
	uint64_t end = start + length;
	if (want >= end) return 0;
	uint64_t chunkEnd = chunkStart + chunkLength;
	if (want < chunkStart || want >= chunkEnd) return 0;
	uint64_t n = (end < chunkEnd ? end : chunkEnd) - want;
	memcpy(dest + already, chunk + (want - chunkStart), (size_t)n);
	return (size_t)n;
}

// Dilimin başlığı tamamlandıysa yükleme komutlarından LC_CODE_SIGNATURE'ı bulur.
static void parseSliceHeader(BSCSSlice *slice)
{
	const uint8_t *h = slice->header;
	size_t len = slice->headerLength;
	slice->headerParsed = 1;
	if (len < 28) { slice->sigState = BSCSSigNone; return; }
	uint32_t magic = le32(h);
	size_t headerSize = magic == 0xfeedfacfu ? 32 : (magic == 0xfeedfaceu ? 28 : 0);
	if (!headerSize) { slice->sigState = BSCSSigNone; return; }
	slice->cputype = le32(h + 4);
	slice->cpusubtype = le32(h + 8);
	uint32_t ncmds = le32(h + 16);
	size_t offset = headerSize;
	for (uint32_t i = 0; i < ncmds && offset + 8 <= len; i++) {
		uint32_t cmd = le32(h + offset), cmdsize = le32(h + offset + 4);
		if (cmdsize < 8) break;
		if (cmd == BSCS_LC_CODE_SIGNATURE && offset + 16 <= len) {
			uint32_t dataoff = le32(h + offset + 8), datasize = le32(h + offset + 12);
			if (datasize == 0 || datasize > BSCS_SIG_CAP) break;
			slice->sigOffset = slice->offset + dataoff;
			slice->sigLength = datasize;
			slice->sig = malloc(datasize);
			slice->sigState = slice->sig ? BSCSSigCapturing : BSCSSigNone;
			return;
		}
		offset += cmdsize;
	}
	slice->sigState = BSCSSigNone;
}

// Bu parçayı (dosyadaki chunkStart konumundan başlayan) dilimlerin başlık ve imza pencerelerine dağıtır.
static void processSlices(BSCSScanner *s, uint64_t chunkStart, const uint8_t *data, size_t length)
{
	for (int i = 0; i < s->sliceCount; i++) {
		BSCSSlice *slice = &s->slices[i];
		if (!slice->headerParsed) {
			if (!slice->header) {
				uint64_t cap = BSCS_HEADER_CAP;
				if (slice->size != UINT64_MAX && slice->size < cap) cap = slice->size;
				slice->headerWanted = (size_t)cap;
				slice->header = malloc(slice->headerWanted);
				if (!slice->header) { slice->headerParsed = 1; slice->sigState = BSCSSigNone; continue; }
			}
			slice->headerLength += copyWindow(slice->offset, slice->headerWanted, slice->headerLength, slice->header, chunkStart, data, length);
			// Yükleme komutlarının hepsi geldiyse çözümle (sizeofcmds başlıkta yazar).
			if (slice->headerLength >= 32) {
				size_t need = (le32(slice->header) == 0xfeedfacfu ? 32 : 28) + le32(slice->header + 20);
				if (need > slice->headerWanted) need = slice->headerWanted;
				if (slice->headerLength >= need) parseSliceHeader(slice);
			} else if (slice->headerLength == slice->headerWanted) {
				parseSliceHeader(slice);
			}
		}
		if (slice->sigState == BSCSSigCapturing) {
			slice->sigHave += copyWindow(slice->sigOffset, slice->sigLength, slice->sigHave, slice->sig, chunkStart, data, length);
			if (slice->sigHave == slice->sigLength) slice->sigState = BSCSSigDone;
		}
	}
}

void BSCSScannerFeed(BSCSScanner *s, const uint8_t *data, size_t length)
{
	if (!s) return;
	if (!data || !length || s->headParsed < 0) { s->position += length; return; }
	uint64_t chunkStart = s->position;

	if (s->headLength < BSCS_HEAD_CAP && chunkStart < BSCS_HEAD_CAP)
		s->headLength += copyWindow(0, BSCS_HEAD_CAP, s->headLength, s->head, chunkStart, data, length);
	if (!s->headParsed) {
		s->headParsed = parseHead(s);
		// Başlık bu parçada çözüldüyse önceki parçalarda gelen baytlar (başlık tamponunda duruyor) dilimlere verilir.
		if (s->headParsed > 0 && chunkStart > 0) processSlices(s, 0, s->head, (size_t)chunkStart);
	}
	if (s->headParsed > 0) processSlices(s, chunkStart, data, length);
	s->position += length;
}

int BSCSScannerFinished(const BSCSScanner *s)
{
	if (!s) return 1;
	if (s->headParsed < 0) return 1;
	if (s->headParsed == 0) return 0;
	for (int i = 0; i < s->sliceCount; i++)
		if (!s->slices[i].headerParsed || s->slices[i].sigState == BSCSSigCapturing) return 0;
	return 1;
}

// iOS'un bu cihazda yükleyeceği dilim: arm64e > arm64 > ilk dilim.
static const BSCSSlice *preferredSlice(const BSCSScanner *s)
{
	const BSCSSlice *arm64 = NULL, *arm64e = NULL, *first = NULL;
	for (int i = 0; i < s->sliceCount; i++) {
		const BSCSSlice *slice = &s->slices[i];
		if (slice->sigState != BSCSSigDone) continue;
		if (!first) first = slice;
		if (slice->cputype == BSCS_CPU_ARM64) {
			if ((slice->cpusubtype & 0xff) == 2) { if (!arm64e) arm64e = slice; }
			else if (!arm64) arm64 = slice;
		}
	}
	return arm64e ? arm64e : (arm64 ? arm64 : first);
}

int BSCodeSignParseBlob(const uint8_t *sb, size_t length, BSCodeSignInfo *out)
{
	if (!sb || !out || length < 12) return -1;
	if (be32(sb) != 0xfade0cc0u) return -1;   // gömülü imza süper bloğu
	uint32_t total = be32(sb + 4), count = be32(sb + 8);
	if (total > length) total = (uint32_t)length;
	if (count > 64 || 12 + (uint64_t)count * 8 > total) return -1;
	int bestHash = -1;
	out->cdVersion = 0; out->hasEntitlements = 0; out->hasDEREntitlements = 0;
	for (uint32_t i = 0; i < count; i++) {
		uint32_t type = be32(sb + 12 + i * 8), offset = be32(sb + 16 + i * 8);
		if ((uint64_t)offset + 8 > total) continue;
		const uint8_t *blob = sb + offset;
		uint32_t magic = be32(blob);
		if ((type == 0 || (type >= 0x1000 && type < 0x1005)) && magic == 0xfade0c02u && (uint64_t)offset + 40 <= total) {
			// CodeDirectory: sürüm +8, özet türü +37 (1 = SHA-1, 2 = SHA-256 ...). En güçlü özetli olan esas alınır.
			int hashType = blob[37];
			if (hashType > bestHash) { bestHash = hashType; out->cdVersion = be32(blob + 8); }
		} else if (type == 5 && magic == 0xfade7171u) {
			out->hasEntitlements = 1;
		} else if (type == 7 && magic == 0xfade7172u) {
			out->hasDEREntitlements = 1;
		}
	}
	return bestHash < 0 ? -1 : 0;
}

int BSCSScannerResult(const BSCSScanner *s, BSCodeSignInfo *out)
{
	if (!s || !out) return -1;
	memset(out, 0, sizeof(*out));
	out->sliceCount = s->sliceCount;
	const BSCSSlice *slice = preferredSlice(s);
	if (!slice) return -1;
	if (BSCodeSignParseBlob(slice->sig, slice->sigLength, out) != 0) return -1;
	out->cputype = slice->cputype;
	out->cpusubtype = slice->cpusubtype;
	return 0;
}

#pragma mark - Hızlı yollar

int BSCodeSignParseHead(const uint8_t *prefix, size_t length, BSCSSliceInfo *slices, int max)
{
	if (!prefix || length < 8 || max < 1) return -1;
	uint32_t magic = be32(prefix);
	if (magic == 0xcafebabeu || magic == 0xcafebabfu) {
		uint32_t count = be32(prefix + 4);
		size_t entrySize = magic == 0xcafebabeu ? 20 : 32;
		if (count == 0 || count > (uint32_t)max || 8 + count * entrySize > length) return -1;
		for (uint32_t i = 0; i < count; i++) {
			const uint8_t *e = prefix + 8 + i * entrySize;
			slices[i].cputype = be32(e);
			slices[i].cpusubtype = be32(e + 4);
			slices[i].offset = entrySize == 20 ? be32(e + 8) : be64(e + 8);
			slices[i].size = entrySize == 20 ? be32(e + 12) : be64(e + 16);
		}
		return (int)count;
	}
	uint32_t m = le32(prefix);
	if (m == 0xfeedfaceu || m == 0xfeedfacfu) {
		slices[0].cputype = le32(prefix + 4);
		slices[0].cpusubtype = le32(prefix + 8);
		slices[0].offset = 0;
		slices[0].size = 0;   // bilinmiyor: dosyanın tamamı
		return 1;
	}
	return -1;
}

int BSCodeSignPreferredSlice(const BSCSSliceInfo *slices, int count)
{
	int arm64 = -1, arm64e = -1;
	for (int i = 0; i < count; i++) {
		if (slices[i].cputype != BSCS_CPU_ARM64) continue;
		if ((slices[i].cpusubtype & 0xff) == 2) { if (arm64e < 0) arm64e = i; }
		else if (arm64 < 0) arm64 = i;
	}
	return arm64e >= 0 ? arm64e : (arm64 >= 0 ? arm64 : (count > 0 ? 0 : -1));
}

int BSCodeSignFindSignature(const uint8_t *header, size_t length, uint32_t *dataoff, uint32_t *datasize)
{
	if (!header || length < 28) return -1;
	uint32_t magic = le32(header);
	size_t offset = magic == 0xfeedfacfu ? 32 : (magic == 0xfeedfaceu ? 28 : 0);
	if (!offset) return -1;
	uint32_t ncmds = le32(header + 16);
	for (uint32_t i = 0; i < ncmds && offset + 8 <= length; i++) {
		uint32_t cmd = le32(header + offset), cmdsize = le32(header + offset + 4);
		if (cmdsize < 8) return -1;
		if (cmd == BSCS_LC_CODE_SIGNATURE && offset + 16 <= length) {
			*dataoff = le32(header + offset + 8);
			*datasize = le32(header + offset + 12);
			return *datasize ? 0 : -1;
		}
		offset += cmdsize;
	}
	return -1;
}

// Bir alanın (big-endian, n bayt) olası değerlerinden hangileri bilinen baytlarla uyuşuyor?
// Bilinen bayt: iki açılışta aynı çıkan. Tek aday kalırsa değer kesin demektir.
static int resolveField(const uint8_t *a, const uint8_t *b, int n, const uint32_t *candidates, int count, uint32_t *value)
{
	int matches = 0;
	for (int c = 0; c < count; c++) {
		int ok = 1;
		for (int i = 0; i < n && ok; i++) {
			uint8_t expected = (uint8_t)(candidates[c] >> (8 * (n - 1 - i)));
			if (a[i] == b[i] && a[i] != expected) ok = 0;
		}
		if (ok) { matches++; *value = candidates[c]; }
	}
	return matches == 1 ? 0 : -1;
}

// İki açılışta da aynı (kesin) olan 4 baytlık sihirli sayı: 1 var, 0 yok, -1 belirsiz.
static int magicAt(const uint8_t *a, const uint8_t *b, size_t p, uint32_t magic)
{
	int inA = be32(a + p) == magic, inB = be32(b + p) == magic;
	if (inA && inB) return 1;
	if (inA || inB) return -1;
	return 0;
}

int BSCodeSignFromTail(const uint8_t *a, const uint8_t *b, size_t length, BSCodeSignInfo *out)
{
	if (!a || !b || !out || length < 64) return -1;
	static const uint32_t versions[] = { 0x20000, 0x20001, 0x20100, 0x20200, 0x20300, 0x20400, 0x20500, 0x20600 };
	static const uint32_t hashTypes[] = { 1, 2, 3, 4 };
	size_t floor = length > BSCS_SIG_CAP ? length - BSCS_SIG_CAP : 0;
	// İmza dilimin sonundadır: sondan geriye ilk süper blok (ardından en az bir CodeDirectory gelen).
	for (size_t p = length - 12 + 1; p-- > floor; ) {
		if (magicAt(a, b, p, 0xfade0cc0u) != 1) continue;
		int ent = 0, der = 0, uncertain = 0, cdCount = 0;
		uint32_t bestVersion = 0; int bestHash = -1;
		uint32_t anyVersion = 0; int versionsDiffer = 0, hashUnknown = 0;
		// Dizin alanları bilinmeyen veriye dayanabileceği için bloklar sihirli sayılarından bulunur.
		for (size_t q = p + 12; q + 4 <= length; q++) {
			if (a[q] != 0xfa && b[q] != 0xfa) continue;
			int m;
			if ((m = magicAt(a, b, q, 0xfade7171u)) != 0) { if (m < 0) uncertain = 1; else ent = 1; continue; }
			if ((m = magicAt(a, b, q, 0xfade7172u)) != 0) { if (m < 0) uncertain = 1; else der = 1; continue; }
			if ((m = magicAt(a, b, q, 0xfade0c02u)) == 0) continue;
			if (m < 0 || q + 40 > length) { uncertain = 1; continue; }
			uint32_t version = 0, hashType = 0;
			if (resolveField(a + q + 8, b + q + 8, 4, versions, 8, &version) != 0) return -2;
			cdCount++;
			if (cdCount == 1) anyVersion = version; else if (version != anyVersion) versionsDiffer = 1;
			if (resolveField(a + q + 37, b + q + 37, 1, hashTypes, 4, &hashType) != 0) { hashUnknown = 1; continue; }
			if ((int)hashType > bestHash) { bestHash = (int)hashType; bestVersion = version; }
		}
		if (cdCount == 0) continue;   // bu bir süper blok değilmiş (rastgele eşleşme)
		if (uncertain) return -2;
		// Özet türü okunamayan bir CodeDirectory varsa ve sürümler farklıysa hangisinin esas olduğu bilinemez.
		if (hashUnknown && versionsDiffer) return -2;
		memset(out, 0, sizeof(*out));
		out->cdVersion = bestHash >= 0 ? bestVersion : anyVersion;
		out->hasEntitlements = ent;
		out->hasDEREntitlements = der;
		return 0;
	}
	return -1;
}

int BSCodeSignIsModern(const BSCodeSignInfo *info)
{
	if (!info) return 0;
	if (info->cdVersion < 0x20400u) return 0;
	if (info->hasEntitlements && !info->hasDEREntitlements) return 0;
	return 1;
}
