#ifndef BSREMOTEZIP_H
#define BSREMOTEZIP_H

#include <stdint.h>
#include <stddef.h>

// Uzaktaki (indirilmemiş) bir IPA'nın sadece gereken parçalarını okumak için zip çözümleme.
// ipatool'un get-version-metadata yöntemi: dosyanın sonundan zip dizini okunur, ana uygulamanın
// Info.plist kaydı bulunur, sadece o kayıt indirilip açılır. Saf C (Linux'ta test edilebilir).

typedef struct {
	uint64_t localOffset;      // yerel başlığın dosyadaki yeri
	uint64_t compressedSize;
	uint64_t size;
	uint16_t method;           // 0: stored, 8: deflate
	int64_t modified;          // Unix zamanı (UTC). Önce 0x5455 genişletilmiş zaman, yoksa DOS zamanı (UTC kabul edilir)
	uint32_t nameOffset;       // kaydın adının merkezi dizindeki yeri (cd + nameOffset)
	uint16_t nameLength;
} BSRZEntry;

// Dosyanın son tailLen baytından merkezi dizinin yerini bulur.
// 0: bulundu, -1: zip değil / bozuk, -2: ZIP64 kaydı bu parçanın dışında (daha uzun bir son parça gerekli).
int BSRZParseTail(const uint8_t *tail, size_t tailLen, uint64_t fileSize, uint64_t *cdOffset, uint64_t *cdSize);

// Merkezi dizinde "Payload/<ad>.app/Info.plist" kaydını bulur. 0: bulundu, -1: yok.
int BSRZFindMainInfoPlist(const uint8_t *cd, size_t cdLen, BSRZEntry *out);

// Merkezi dizinde adı tam olarak name olan kaydı bulur. 0: bulundu, -1: yok.
int BSRZFindEntryNamed(const uint8_t *cd, size_t cdLen, const char *name, size_t nameLen, BSRZEntry *out);

// Yerel başlığın uzunluğunu (verinin başladığı yere kadar) döndürür; geçersizse -1.
int64_t BSRZLocalHeaderLength(const uint8_t *header, size_t len);

#endif /* BSREMOTEZIP_H */
