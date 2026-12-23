#import <Foundation/Foundation.h>
#include "BSZipReader.h"

// --- C ÇEKİRDEK BAŞLANGIÇ ---
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <dlfcn.h>
#include <zlib.h>

struct BSZipArchive {
	FILE *file;
	uint64_t fileSize;
	BSZipEntry *entries;
	size_t count;
};

static uint16_t bsz_le16(const uint8_t *p) { return (uint16_t)(p[0] | (p[1] << 8)); }
static uint32_t bsz_le32(const uint8_t *p) { return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24); }
static uint64_t bsz_le64(const uint8_t *p) { return (uint64_t)bsz_le32(p) | ((uint64_t)bsz_le32(p + 4) << 32); }

size_t BSZipReadRaw(BSZipArchive *zip, uint64_t offset, void *buffer, size_t length)
{
	if (!zip || offset >= zip->fileSize) return 0;
	if (fseeko(zip->file, (off_t)offset, SEEK_SET) != 0) return 0;
	return fread(buffer, 1, length, zip->file);
}

#pragma mark zlib (çalışma anında yüklenir)

typedef int (*bsz_inflateInit2_t)(z_streamp, int, const char *, int);
typedef int (*bsz_inflate_t)(z_streamp, int);
typedef int (*bsz_inflateEnd_t)(z_streamp);
static bsz_inflateInit2_t bsz_inflateInit2;
static bsz_inflate_t bsz_inflate;
static bsz_inflateEnd_t bsz_inflateEnd;
// Ortadan açma için (yoksa o özellik kullanılmaz)
typedef int (*bsz_inflatePrime_t)(z_streamp, int, int);
typedef int (*bsz_inflateSetDictionary_t)(z_streamp, const Bytef *, uInt);
static bsz_inflatePrime_t bsz_inflatePrime;
static bsz_inflateSetDictionary_t bsz_inflateSetDictionary;

static int bsz_load_zlib(void)
{
	if (bsz_inflate) return 1;
	const char *paths[] = { "/usr/lib/libz.1.dylib", "/usr/lib/libz.dylib", "libz.so.1", "libz.so" };
	void *h = NULL;
	for (size_t i = 0; i < sizeof(paths) / sizeof(paths[0]) && !h; i++) h = dlopen(paths[i], RTLD_NOW);
	if (!h) return 0;
	bsz_inflateInit2 = (bsz_inflateInit2_t)dlsym(h, "inflateInit2_");
	bsz_inflateEnd = (bsz_inflateEnd_t)dlsym(h, "inflateEnd");
	bsz_inflate = (bsz_inflate_t)dlsym(h, "inflate");
	bsz_inflatePrime = (bsz_inflatePrime_t)dlsym(h, "inflatePrime");
	bsz_inflateSetDictionary = (bsz_inflateSetDictionary_t)dlsym(h, "inflateSetDictionary");
	return bsz_inflate && bsz_inflateInit2 && bsz_inflateEnd;
}

#pragma mark Açma

static void bsz_free_entries(BSZipArchive *zip)
{
	for (size_t i = 0; i < zip->count; i++) free(zip->entries[i].name);
	free(zip->entries);
	zip->entries = NULL;
	zip->count = 0;
}

BSZipArchive *BSZipOpen(const char *path)
{
	FILE *f = fopen(path, "rb");
	if (!f) return NULL;
	BSZipArchive *zip = calloc(1, sizeof(BSZipArchive));
	if (!zip) { fclose(f); return NULL; }
	zip->file = f;
	fseeko(f, 0, SEEK_END);
	zip->fileSize = (uint64_t)ftello(f);
	if (zip->fileSize < 22) goto fail;

	// Merkezi dizin sonunu (EOCD) dosyanın sonunda ara
	{
		uint64_t tailLen = zip->fileSize < 65557 ? zip->fileSize : 65557;
		uint64_t tailStart = zip->fileSize - tailLen;
		uint8_t *tail = malloc((size_t)tailLen);
		if (!tail) goto fail;
		if (BSZipReadRaw(zip, tailStart, tail, (size_t)tailLen) != tailLen) { free(tail); goto fail; }
		int64_t eocd = -1;
		for (int64_t i = (int64_t)tailLen - 22; i >= 0; i--) {
			if (bsz_le32(tail + i) == 0x06054b50u) { eocd = i; break; }
		}
		if (eocd < 0) { free(tail); goto fail; }
		uint64_t count = bsz_le16(tail + eocd + 10);
		uint64_t cdSize = bsz_le32(tail + eocd + 12);
		uint64_t cdOffset = bsz_le32(tail + eocd + 16);
		uint64_t eocdAbs = tailStart + (uint64_t)eocd;
		free(tail);

		// ZIP64 ise asıl değerler ZIP64 kaydında
		if ((count == 0xFFFF || cdSize == 0xFFFFFFFFu || cdOffset == 0xFFFFFFFFu) && eocdAbs >= 20) {
			uint8_t loc[20];
			if (BSZipReadRaw(zip, eocdAbs - 20, loc, 20) == 20 && bsz_le32(loc) == 0x07064b50u) {
				uint64_t z64 = bsz_le64(loc + 8);
				uint8_t rec[56];
				if (BSZipReadRaw(zip, z64, rec, 56) == 56 && bsz_le32(rec) == 0x06064b50u) {
					count = bsz_le64(rec + 32);
					cdSize = bsz_le64(rec + 40);
					cdOffset = bsz_le64(rec + 48);
				}
			}
		}
		if (cdOffset + cdSize > zip->fileSize || cdSize > 512ull * 1024 * 1024 || count > 4000000) goto fail;

		uint8_t *cd = malloc((size_t)cdSize + 1);
		if (!cd) goto fail;
		if (BSZipReadRaw(zip, cdOffset, cd, (size_t)cdSize) != cdSize) { free(cd); goto fail; }
		zip->entries = calloc((size_t)(count ? count : 1), sizeof(BSZipEntry));
		if (!zip->entries) { free(cd); goto fail; }

		uint64_t pos = 0;
		for (uint64_t i = 0; i < count && pos + 46 <= cdSize; i++) {
			const uint8_t *p = cd + pos;
			if (bsz_le32(p) != 0x02014b50u) break;
			uint16_t method = bsz_le16(p + 10);
			uint64_t comp = bsz_le32(p + 20);
			uint64_t size = bsz_le32(p + 24);
			uint16_t nameLen = bsz_le16(p + 28);
			uint16_t extraLen = bsz_le16(p + 30);
			uint16_t commentLen = bsz_le16(p + 32);
			uint64_t local = bsz_le32(p + 42);
			if (pos + 46 + nameLen + extraLen + commentLen > cdSize) break;

			// ZIP64 ek alanı: 0xFFFFFFFF olan değerler sırayla burada
			const uint8_t *extra = p + 46 + nameLen;
			uint16_t e = 0;
			while (e + 4 <= extraLen) {
				uint16_t tag = bsz_le16(extra + e);
				uint16_t len = bsz_le16(extra + e + 2);
				if (e + 4 + len > extraLen) break;
				if (tag == 0x0001) {
					const uint8_t *z = extra + e + 4;
					uint16_t used = 0;
					if (size == 0xFFFFFFFFu && used + 8 <= len) { size = bsz_le64(z + used); used += 8; }
					if (comp == 0xFFFFFFFFu && used + 8 <= len) { comp = bsz_le64(z + used); used += 8; }
					if (local == 0xFFFFFFFFu && used + 8 <= len) { local = bsz_le64(z + used); used += 8; }
				}
				e += 4 + len;
			}

			BSZipEntry *entry = &zip->entries[zip->count];
			entry->name = malloc(nameLen + 1);
			if (!entry->name) break;
			memcpy(entry->name, p + 46, nameLen);
			entry->name[nameLen] = 0;
			entry->method = method;
			entry->compressedSize = comp;
			entry->size = size;
			entry->localOffset = local;
			zip->count++;
			pos += 46 + nameLen + extraLen + commentLen;
		}
		free(cd);
	}
	return zip;

fail:
	BSZipClose(zip);
	return NULL;
}

void BSZipClose(BSZipArchive *zip)
{
	if (!zip) return;
	bsz_free_entries(zip);
	if (zip->file) fclose(zip->file);
	free(zip);
}

size_t BSZipCount(BSZipArchive *zip) { return zip ? zip->count : 0; }

const BSZipEntry *BSZipEntryAt(BSZipArchive *zip, size_t index)
{
	return (zip && index < zip->count) ? &zip->entries[index] : NULL;
}

const BSZipEntry *BSZipFind(BSZipArchive *zip, const char *name)
{
	if (!zip || !name) return NULL;
	for (size_t i = 0; i < zip->count; i++) if (strcmp(zip->entries[i].name, name) == 0) return &zip->entries[i];
	return NULL;
}

#pragma mark Okuma

// Yerel başlığı atlayıp verinin başladığı yeri bulur
static int64_t bsz_data_offset(BSZipArchive *zip, const BSZipEntry *entry)
{
	uint8_t h[30];
	if (BSZipReadRaw(zip, entry->localOffset, h, 30) != 30 || bsz_le32(h) != 0x04034b50u) return -1;
	uint64_t off = entry->localOffset + 30 + bsz_le16(h + 26) + bsz_le16(h + 28);
	if (off + entry->compressedSize > zip->fileSize) return -1;
	return (int64_t)off;
}

int64_t BSZipStoredDataOffset(BSZipArchive *zip, const BSZipEntry *entry)
{
	if (!zip || !entry || entry->method != 0) return -1;
	return bsz_data_offset(zip, entry);
}

int64_t BSZipRead(BSZipArchive *zip, const BSZipEntry *entry, uint64_t maxBytes, uint8_t **out)
{
	*out = NULL;
	if (!zip || !entry) return -1;
	int64_t dataOffset = bsz_data_offset(zip, entry);
	if (dataOffset < 0) return -1;
	uint64_t want = entry->size;
	if (maxBytes && want > maxBytes) want = maxBytes;
	if (want > 256ull * 1024 * 1024) return -1;   // bellek güvenliği
	uint8_t *buf = malloc((size_t)(want ? want : 1));
	if (!buf) return -1;

	if (entry->method == 0) {
		if (BSZipReadRaw(zip, (uint64_t)dataOffset, buf, (size_t)want) != want) { free(buf); return -1; }
		*out = buf;
		return (int64_t)want;
	}
	if (entry->method != 8 || !bsz_load_zlib()) { free(buf); return -1; }

	z_stream s;
	memset(&s, 0, sizeof(s));
	if (bsz_inflateInit2(&s, -MAX_WBITS, ZLIB_VERSION, (int)sizeof(z_stream)) != Z_OK) { free(buf); return -1; }
	uint8_t in[65536];
	uint64_t remaining = entry->compressedSize;
	uint64_t readPos = (uint64_t)dataOffset;
	uint64_t produced = 0;
	int status = Z_OK;
	while (produced < want && status != Z_STREAM_END) {
		if (s.avail_in == 0) {
			if (remaining == 0) break;
			size_t chunk = remaining < sizeof(in) ? (size_t)remaining : sizeof(in);
			if (BSZipReadRaw(zip, readPos, in, chunk) != chunk) break;
			readPos += chunk;
			remaining -= chunk;
			s.next_in = in;
			s.avail_in = (uInt)chunk;
		}
		uint64_t space = want - produced;
		s.next_out = buf + produced;
		s.avail_out = (uInt)(space > 0x40000000u ? 0x40000000u : space);
		uInt before = s.avail_out;
		status = bsz_inflate(&s, Z_NO_FLUSH);
		produced += before - s.avail_out;
		if (status != Z_OK && status != Z_STREAM_END) break;
	}
	bsz_inflateEnd(&s);
	if (produced < want) { free(buf); return -1; }
	*out = buf;
	return (int64_t)produced;
}

// Bellekteki ham deflate verisini açar (uzaktan okunan zip parçaları için). outSize: beklenen boyut.
int64_t BSZipInflateBuffer(const uint8_t *in, size_t inLen, uint64_t outSize, uint8_t **out)
{
	*out = NULL;
	if (outSize > 64ull * 1024 * 1024 || !bsz_load_zlib()) return -1;
	uint8_t *buf = malloc((size_t)(outSize ? outSize : 1));
	if (!buf) return -1;
	z_stream s;
	memset(&s, 0, sizeof(s));
	if (bsz_inflateInit2(&s, -MAX_WBITS, ZLIB_VERSION, (int)sizeof(z_stream)) != Z_OK) { free(buf); return -1; }
	s.next_in = (Bytef *)in;
	s.avail_in = (uInt)inLen;
	s.next_out = buf;
	s.avail_out = (uInt)outSize;
	int status = bsz_inflate(&s, Z_FINISH);
	uint64_t produced = outSize - s.avail_out;
	bsz_inflateEnd(&s);
	if ((status != Z_STREAM_END && status != Z_OK && status != Z_BUF_ERROR) || produced != outSize) { free(buf); return -1; }
	*out = buf;
	return (int64_t)produced;
}
int64_t BSZipInflatePrefix(const uint8_t *in, size_t inLen, size_t maxOut, uint8_t **out)
{
	*out = NULL;
	if (!in || inLen == 0 || maxOut == 0 || maxOut > 16u * 1024 * 1024 || !bsz_load_zlib()) return -1;
	uint8_t *buf = malloc(maxOut);
	if (!buf) return -1;
	z_stream s;
	memset(&s, 0, sizeof(s));
	if (bsz_inflateInit2(&s, -MAX_WBITS, ZLIB_VERSION, (int)sizeof(z_stream)) != Z_OK) { free(buf); return -1; }
	s.next_in = (Bytef *)in;
	s.avail_in = (uInt)inLen;
	s.next_out = buf;
	s.avail_out = (uInt)maxOut;
	int status = bsz_inflate(&s, Z_SYNC_FLUSH);
	size_t produced = maxOut - s.avail_out;
	bsz_inflateEnd(&s);
	// Girdi yarım kesildiği için Z_BUF_ERROR da normal: üretilen kısım geçerli.
	if ((status != Z_OK && status != Z_STREAM_END && status != Z_BUF_ERROR) || produced == 0) { free(buf); return -1; }
	*out = buf;
	return (int64_t)produced;
}
#pragma mark Akış hâlinde açma

struct BSZipInflater {
	z_stream stream;
	int done;      // 1: deflate akışı bitti, -1: hata
};

BSZipInflater *BSZipInflaterCreate(void)
{
	if (!bsz_load_zlib()) return NULL;
	BSZipInflater *inf = calloc(1, sizeof(BSZipInflater));
	if (!inf) return NULL;
	if (bsz_inflateInit2(&inf->stream, -MAX_WBITS, ZLIB_VERSION, (int)sizeof(z_stream)) != Z_OK) { free(inf); return NULL; }
	return inf;
}

int BSZipInflaterFeed(BSZipInflater *inf, const uint8_t *in, size_t inLen, BSZipSink sink, void *context)
{
	if (!inf) return -1;
	if (inf->done) return inf->done;
	uint8_t out[65536];
	inf->stream.next_in = (Bytef *)in;
	inf->stream.avail_in = (uInt)inLen;
	do {
		inf->stream.next_out = out;
		inf->stream.avail_out = sizeof(out);
		int status = bsz_inflate(&inf->stream, Z_NO_FLUSH);
		size_t produced = sizeof(out) - inf->stream.avail_out;
		if (produced && sink && sink(context, out, produced)) { inf->done = 2; return 2; }
		if (status == Z_STREAM_END) { inf->done = 1; return 1; }
		if (status == Z_BUF_ERROR && inf->stream.avail_in == 0) break;   // daha fazla girdi gerekiyor
		if (status != Z_OK && status != Z_BUF_ERROR) { inf->done = -1; return -1; }
	} while (inf->stream.avail_in > 0 || inf->stream.avail_out == 0);
	return 0;
}

void BSZipInflaterFree(BSZipInflater *inf)
{
	if (!inf) return;
	bsz_inflateEnd(&inf->stream);
	free(inf);
}

int BSZipStream(BSZipArchive *zip, const BSZipEntry *entry, BSZipSink sink, void *context)
{
	if (!zip || !entry || !sink) return -1;
	int64_t dataOffset = bsz_data_offset(zip, entry);
	if (dataOffset < 0) return -1;
	uint8_t buf[65536];
	uint64_t remaining = entry->compressedSize, pos = (uint64_t)dataOffset;
	BSZipInflater *inf = NULL;
	if (entry->method == 8) { inf = BSZipInflaterCreate(); if (!inf) return -1; }
	else if (entry->method != 0) return -1;
	int result = 0;
	while (remaining > 0) {
		size_t chunk = remaining < sizeof(buf) ? (size_t)remaining : sizeof(buf);
		if (BSZipReadRaw(zip, pos, buf, chunk) != chunk) { result = -1; break; }
		pos += chunk;
		remaining -= chunk;
		if (inf) {
			int r = BSZipInflaterFeed(inf, buf, chunk, sink, context);
			if (r == 2) { result = 1; break; }
			if (r == 1) break;
			if (r < 0) { result = -1; break; }
		} else if (sink(context, buf, chunk)) { result = 1; break; }
	}
	BSZipInflaterFree(inf);
	return result;
}
// mark Ortadan açma (deflate akışının sonunu, başını açmadan)
//
// Deflate verisi baştan açılmak üzere tasarlanmıştır, ama bloklardan oluşur. Sondaki bir parçanın içinde
// bir blok başı bulunursa oradan sona kadar açılabilir. İki sorun var:
//  1. Blok başları bayta hizalı değil ve işaretleri yok: her bit konumu denenir; önce ucuz bir başlık
//     kontrolü (Huffman tabloları tutarlı mı), geçerse zlib ile akışın sonuna kadar açılır. Yanlış
//     konumlar ya hemen hata verir ya da akışın sonuna tam olarak varamaz.
//  2. Geri başvurular (32 KB'a kadar geriye kopya) başlangıçtan önceki, bilinmeyen veriye uzanabilir:
//     o kısım sözlükle (fill baytı) doldurulur. Çağıran, iki farklı fill ile açıp karşılaştırarak
//     hangi baytların bilinmeyene bağlı olduğunu anlar.

typedef struct { const uint8_t *data; size_t len; uint64_t bit; int fail; } bsz_bits;

static unsigned bsz_getbits(bsz_bits *b, int n)
{
	unsigned v = 0;
	for (int i = 0; i < n; i++) {
		uint64_t byte = b->bit >> 3;
		if (byte >= b->len) { b->fail = 1; return 0; }
		v |= (unsigned)((b->data[byte] >> (b->bit & 7)) & 1) << i;
		b->bit++;
	}
	return v;
}

typedef struct { short count[16]; short symbol[320]; } bsz_huff;

// puff.c'deki gibi: <0 fazla, >0 eksik, 0 tam
static int bsz_construct(bsz_huff *h, const short *length, int n)
{
	memset(h->count, 0, sizeof(h->count));
	for (int s = 0; s < n; s++) h->count[length[s]]++;
	if (h->count[0] == n) return 0;
	int left = 1;
	for (int len = 1; len < 16; len++) { left <<= 1; left -= h->count[len]; if (left < 0) return left; }
	short offs[16]; offs[1] = 0;
	for (int len = 1; len < 15; len++) offs[len + 1] = offs[len] + h->count[len];
	for (int s = 0; s < n; s++) if (length[s]) h->symbol[offs[length[s]]++] = (short)s;
	return left;
}

static int bsz_decode(bsz_bits *b, const bsz_huff *h)
{
	int code = 0, first = 0, index = 0;
	for (int len = 1; len < 16; len++) {
		code |= (int)bsz_getbits(b, 1);
		if (b->fail) return -1;
		int count = h->count[len];
		if (code - count < first) return h->symbol[index + (code - first)];
		index += count; first += count; first <<= 1; code <<= 1;
	}
	return -1;
}

// Bu bit konumunda geçerli görünen bir (son olmayan) blok başı var mı?
static int bsz_plausible_block(const uint8_t *in, size_t len, uint64_t bit)
{
	bsz_bits b = { in, len, bit, 0 };
	unsigned last = bsz_getbits(&b, 1), type = bsz_getbits(&b, 2);
	if (b.fail || last) return 0;
	if (type == 0) {
		b.bit = (b.bit + 7) & ~(uint64_t)7;
		unsigned l = bsz_getbits(&b, 16), nl = bsz_getbits(&b, 16);
		return !b.fail && (l ^ 0xffffu) == nl;
	}
	if (type != 2) return 0;   // sabit Huffman blokları çok az kısıt taşır, atlanır
	int nlen = (int)bsz_getbits(&b, 5) + 257, ndist = (int)bsz_getbits(&b, 5) + 1, ncode = (int)bsz_getbits(&b, 4) + 4;
	if (b.fail || nlen > 286 || ndist > 30) return 0;
	static const short order[19] = {16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15};
	short lengths[320];
	memset(lengths, 0, sizeof(lengths));
	for (int i = 0; i < ncode; i++) lengths[order[i]] = (short)bsz_getbits(&b, 3);
	if (b.fail) return 0;
	bsz_huff lencode, distcode;
	if (bsz_construct(&lencode, lengths, 19) != 0) return 0;
	int index = 0;
	while (index < nlen + ndist) {
		int symbol = bsz_decode(&b, &lencode);
		if (symbol < 0) return 0;
		if (symbol < 16) { lengths[index++] = (short)symbol; continue; }
		short value = 0; int repeat;
		if (symbol == 16) { if (index == 0) return 0; value = lengths[index - 1]; repeat = 3 + (int)bsz_getbits(&b, 2); }
		else if (symbol == 17) repeat = 3 + (int)bsz_getbits(&b, 3);
		else repeat = 11 + (int)bsz_getbits(&b, 7);
		if (b.fail || index + repeat > nlen + ndist) return 0;
		while (repeat--) lengths[index++] = value;
	}
	if (lengths[256] == 0) return 0;
	int err = bsz_construct(&lencode, lengths, nlen);
	if (err < 0 || (err > 0 && nlen - lencode.count[0] != 1)) return 0;
	err = bsz_construct(&distcode, lengths + nlen, ndist);
	if (err < 0 || (err > 0 && ndist - distcode.count[0] != 1)) return 0;
	return 1;
}

int64_t BSZipInflateFromBit(const uint8_t *in, size_t inLen, uint64_t bit, uint8_t fill, size_t maxOut, uint8_t **out)
{
	*out = NULL;
	if (!in || (bit >> 3) >= inLen || !bsz_load_zlib() || !bsz_inflatePrime || !bsz_inflateSetDictionary) return -1;
	z_stream s;
	memset(&s, 0, sizeof(s));
	if (bsz_inflateInit2(&s, -MAX_WBITS, ZLIB_VERSION, (int)sizeof(z_stream)) != Z_OK) return -1;
	uint8_t dictionary[32768];
	memset(dictionary, fill, sizeof(dictionary));
	int ok = bsz_inflateSetDictionary(&s, dictionary, sizeof(dictionary)) == Z_OK;
	size_t byte = (size_t)(bit >> 3);
	int shift = (int)(bit & 7);
	if (ok && shift) ok = bsz_inflatePrime(&s, 8 - shift, in[byte] >> shift) == Z_OK;
	if (!ok) { bsz_inflateEnd(&s); return -1; }
	s.next_in = (Bytef *)(in + byte + (shift ? 1 : 0));
	s.avail_in = (uInt)(inLen - byte - (shift ? 1 : 0));
	size_t capacity = 1 << 20, produced = 0;
	uint8_t *buf = malloc(capacity);
	int status = Z_OK;
	while (buf) {
		if (produced == capacity) {
			if (capacity >= maxOut) { status = Z_BUF_ERROR; break; }
			size_t bigger = capacity * 2 > maxOut ? maxOut : capacity * 2;
			uint8_t *grown = realloc(buf, bigger);
			if (!grown) { free(buf); buf = NULL; break; }
			buf = grown; capacity = bigger;
		}
		s.next_out = buf + produced;
		s.avail_out = (uInt)(capacity - produced);
		status = bsz_inflate(&s, Z_NO_FLUSH);
		produced = capacity - s.avail_out;
		if (status == Z_STREAM_END) break;
		if (status != Z_OK) break;
		if (s.avail_in == 0 && s.avail_out > 0) { status = Z_BUF_ERROR; break; }   // girdi bitti, akış bitmedi
	}
	unsigned leftover = s.avail_in;
	bsz_inflateEnd(&s);
	// Doğru konum: akış tam girdinin sonunda biter (sonrasında bayt kalmaz).
	if (!buf || status != Z_STREAM_END || leftover != 0 || produced == 0) { free(buf); return -1; }
	*out = buf;
	return (int64_t)produced;
}

int64_t BSZipInflateTail(const uint8_t *in, size_t inLen, size_t searchBytes, uint8_t fill, size_t maxOut, uint64_t *startBit, uint8_t **out)
{
	*out = NULL;
	if (!in || inLen < 16 || !bsz_load_zlib() || !bsz_inflatePrime || !bsz_inflateSetDictionary) return -1;
	if (searchBytes > inLen - 8) searchBytes = inLen - 8;
	for (uint64_t bit = 0; bit < (uint64_t)searchBytes * 8; bit++) {
		if (!bsz_plausible_block(in, inLen, bit)) continue;
		int64_t n = BSZipInflateFromBit(in, inLen, bit, fill, maxOut, out);
		if (n > 0) { if (startBit) *startBit = bit; return n; }
	}
	return -1;
}
// --- C ÇEKİRDEK BİTİŞ ---
