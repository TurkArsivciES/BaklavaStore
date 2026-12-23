// Saf C (Objective-C dosyası olarak derlenir, Nyxian .m dosyalarını derlediği için).
#include "BSRemoteZip.h"
#include <string.h>
#include <time.h>

static uint16_t rz_le16(const uint8_t *p) { return (uint16_t)(p[0] | (p[1] << 8)); }
static uint32_t rz_le32(const uint8_t *p) { return (uint32_t)p[0] | ((uint32_t)p[1] << 8) | ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24); }
static uint64_t rz_le64(const uint8_t *p) { return (uint64_t)rz_le32(p) | ((uint64_t)rz_le32(p + 4) << 32); }

int BSRZParseTail(const uint8_t *tail, size_t tailLen, uint64_t fileSize, uint64_t *cdOffset, uint64_t *cdSize)
{
	if (!tail || tailLen < 22 || fileSize < tailLen) return -1;
	uint64_t tailStart = fileSize - tailLen;
	int64_t eocd = -1;
	size_t lowest = tailLen > 65557 ? tailLen - 65557 : 0;
	for (int64_t i = (int64_t)tailLen - 22; i >= (int64_t)lowest; i--) {
		if (rz_le32(tail + i) == 0x06054b50u) { eocd = i; break; }
	}
	if (eocd < 0) return -1;
	uint64_t entries = rz_le16(tail + eocd + 10);
	uint64_t size = rz_le32(tail + eocd + 12);
	uint64_t offset = rz_le32(tail + eocd + 16);
	if (entries == 0xFFFF || size == 0xFFFFFFFFu || offset == 0xFFFFFFFFu) {
		if (eocd < 20 || rz_le32(tail + eocd - 20) != 0x07064b50u) return -1;
		uint64_t z64 = rz_le64(tail + eocd - 20 + 8);
		if (z64 < tailStart) return -2;
		uint64_t rel = z64 - tailStart;
		if (rel + 56 > tailLen || rz_le32(tail + rel) != 0x06064b50u) return -1;
		size = rz_le64(tail + rel + 40);
		offset = rz_le64(tail + rel + 48);
	}
	if (offset + size > fileSize) return -1;
	*cdOffset = offset;
	*cdSize = size;
	return 0;
}

// DOS tarih/saatini UTC Unix zamanına çevirir
static int64_t rz_dos_to_unix(uint16_t dosTime, uint16_t dosDate)
{
	struct tm t;
	memset(&t, 0, sizeof(t));
	t.tm_year = ((dosDate >> 9) & 0x7F) + 80;
	t.tm_mon = ((dosDate >> 5) & 0x0F) - 1;
	t.tm_mday = dosDate & 0x1F;
	t.tm_hour = (dosTime >> 11) & 0x1F;
	t.tm_min = (dosTime >> 5) & 0x3F;
	t.tm_sec = (dosTime & 0x1F) * 2;
	if (t.tm_mon < 0 || t.tm_mday == 0) return -1;
	return (int64_t)timegm(&t);
}

// "Payload/<ad>.app/Info.plist" mi? (tam olarak üç parça)
static int rz_is_main_info_plist(const uint8_t *name, size_t len)
{
	static const char prefix[] = "Payload/";
	static const char suffix[] = ".app/Info.plist";
	size_t pl = sizeof(prefix) - 1, sl = sizeof(suffix) - 1;
	if (len <= pl + sl || memcmp(name, prefix, pl) != 0 || memcmp(name + len - sl, suffix, sl) != 0) return 0;
	for (size_t i = pl; i < len - sl; i++) if (name[i] == '/') return 0;   // ara klasör olmamalı
	return 1;
}

// Gevşek eşleşme (bazı eski paketler için): başta "./" olabilir, "Payload/" olmayabilir,
// "Info.plist" büyük/küçük harf farklı olabilir. Tek bir ".app/" içermeli ve ondan sonra klasör olmamalı
// (Frameworks/PlugIns içindeki Info.plist'ler alınmaz).
static int rz_is_loose_info_plist(const uint8_t *name, size_t len)
{
	if (len >= 2 && name[0] == '.' && name[1] == '/') { name += 2; len -= 2; }
	static const char suffix[] = ".app/info.plist";
	size_t sl = sizeof(suffix) - 1;
	if (len <= sl) return 0;
	for (size_t i = 0; i < sl; i++) {
		uint8_t c = name[len - sl + i];
		if (c >= 'A' && c <= 'Z') c = (uint8_t)(c + 32);
		if (c != (uint8_t)suffix[i]) return 0;
	}
	// Uygulama klasörünün adında ".app/" bir kez geçmeli
	int apps = 0;
	for (size_t i = 0; i + 5 <= len; i++) if (memcmp(name + i, ".app/", 5) == 0) apps++;
	if (apps != 1) return 0;
	// En fazla bir üst klasör olabilir (Payload/ ya da hiçbiri)
	int slashes = 0;
	for (size_t i = 0; i < len - sl; i++) if (name[i] == '/') slashes++;
	return slashes <= 1;
}

// mode 0: ana Info.plist (kesin), 1: ana Info.plist (gevşek), 2: adı target olan kayıt
static int rz_find(const uint8_t *cd, size_t cdLen, BSRZEntry *out, int mode, const char *target, size_t targetLen)
{
	size_t p = 0;
	while (p + 46 <= cdLen && rz_le32(cd + p) == 0x02014b50u) {
		const uint8_t *h = cd + p;
		uint16_t method = rz_le16(h + 10);
		uint16_t dosTime = rz_le16(h + 12), dosDate = rz_le16(h + 14);
		uint64_t comp = rz_le32(h + 20), size = rz_le32(h + 24);
		uint16_t nameLen = rz_le16(h + 28), extraLen = rz_le16(h + 30), commentLen = rz_le16(h + 32);
		uint64_t local = rz_le32(h + 42);
		size_t next = p + 46 + (size_t)nameLen + extraLen + commentLen;
		if (next > cdLen) return -1;
		const uint8_t *name = h + 46;
		int match = mode == 2 ? (nameLen == targetLen && memcmp(name, target, targetLen) == 0)
		          : mode == 1 ? rz_is_loose_info_plist(name, nameLen) : rz_is_main_info_plist(name, nameLen);
		if (match) {
			int64_t modified = rz_dos_to_unix(dosTime, dosDate);
			const uint8_t *e = name + nameLen, *end = e + extraLen;
			while (e + 4 <= end) {
				uint16_t tag = rz_le16(e), len = rz_le16(e + 2);
				const uint8_t *d = e + 4;
				if (d + len > end) break;
				if (tag == 0x0001) {   // ZIP64: sadece 0xFFFFFFFF olan alanlar, bu sırayla
					const uint8_t *z = d;
					if (size == 0xFFFFFFFFu && z + 8 <= d + len) { size = rz_le64(z); z += 8; }
					if (comp == 0xFFFFFFFFu && z + 8 <= d + len) { comp = rz_le64(z); z += 8; }
					if (local == 0xFFFFFFFFu && z + 8 <= d + len) { local = rz_le64(z); z += 8; }
				} else if (tag == 0x5455 && len >= 5 && (d[0] & 1)) {   // genişletilmiş zaman (UTC)
					modified = (int64_t)(int32_t)rz_le32(d + 1);
				}
				e = d + len;
			}
			out->localOffset = local;
			out->compressedSize = comp;
			out->size = size;
			out->method = method;
			out->modified = modified;
			out->nameOffset = (uint32_t)(p + 46);
			out->nameLength = nameLen;
			return 0;
		}
		p = next;
	}
	return -1;
}

int BSRZFindMainInfoPlist(const uint8_t *cd, size_t cdLen, BSRZEntry *out)
{
	if (rz_find(cd, cdLen, out, 0, NULL, 0) == 0) return 0;
	return rz_find(cd, cdLen, out, 1, NULL, 0);
}

int BSRZFindEntryNamed(const uint8_t *cd, size_t cdLen, const char *name, size_t nameLen, BSRZEntry *out)
{
	if (!name || nameLen == 0) return -1;
	return rz_find(cd, cdLen, out, 2, name, nameLen);
}

int64_t BSRZLocalHeaderLength(const uint8_t *header, size_t len)
{
	if (len < 30 || rz_le32(header) != 0x04034b50u) return -1;
	return 30 + (int64_t)rz_le16(header + 26) + (int64_t)rz_le16(header + 28);
}
