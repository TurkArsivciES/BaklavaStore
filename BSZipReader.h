#ifndef BSZIPREADER_H
#define BSZIPREADER_H

#include <stdint.h>
#include <stddef.h>

// Basit zip okuyucu (IPA'ların içine bakmak için).
// Sıkıştırmasız (stored) ve deflate kayıtlarını, ZIP64'ü destekler.
// Deflate için sistemdeki zlib çalışma anında yüklenir, ayrıca link etmeye gerek yoktur.

typedef struct {
	char *name;
	uint64_t compressedSize;
	uint64_t size;
	uint64_t localOffset;
	uint16_t method;          // 0 = stored, 8 = deflate
} BSZipEntry;

typedef struct BSZipArchive BSZipArchive;

BSZipArchive *BSZipOpen(const char *path);
void BSZipClose(BSZipArchive *zip);

size_t BSZipCount(BSZipArchive *zip);
const BSZipEntry *BSZipEntryAt(BSZipArchive *zip, size_t index);
const BSZipEntry *BSZipFind(BSZipArchive *zip, const char *name);

// Kaydın verisinin ilk maxBytes baytını (0 = tamamı) okur.
// Başarılıysa okunan uzunluğu döner ve *out'a malloc ile ayrılmış tamponu yazar (free ile serbest bırakılır).
// Hata olursa -1 döner.
int64_t BSZipRead(BSZipArchive *zip, const BSZipEntry *entry, uint64_t maxBytes, uint8_t **out);

// Sıkıştırmasız kayıtlar için verinin dosyadaki başlangıç konumu (-1 = hata ya da sıkıştırılmış)
int64_t BSZipStoredDataOffset(BSZipArchive *zip, const BSZipEntry *entry);

// Zip dosyasının kendisini okumak için (stored kayıtlarda doğrudan okuma)
size_t BSZipReadRaw(BSZipArchive *zip, uint64_t offset, void *buffer, size_t length);

// Bellekteki ham deflate verisini açar. Başarılıysa açılan boyutu döner (outSize'a eşit), *out free() ile bırakılır.
int64_t BSZipInflateBuffer(const uint8_t *in, size_t inLen, uint64_t outSize, uint8_t **out);

// Deflate verisinin sadece başını açar (veri yarım kesilmiş olabilir). En fazla maxOut bayt üretir.
// Açılan bayt sayısını döner (0'dan büyükse başarılı), *out free() ile bırakılır. Hata: -1.
int64_t BSZipInflatePrefix(const uint8_t *in, size_t inLen, size_t maxOut, uint8_t **out);

// Akış hâlinde açma: açılan veri parça parça sink'e verilir. sink 0 dışında bir değer dönerse durulur.
typedef int (*BSZipSink)(void *context, const uint8_t *data, size_t length);
typedef struct BSZipInflater BSZipInflater;
BSZipInflater *BSZipInflaterCreate(void);
// Ham deflate verisinin sıradaki parçası. 0: devam, 1: akış bitti, 2: sink durdurdu, -1: hata.
int BSZipInflaterFeed(BSZipInflater *inflater, const uint8_t *in, size_t inLen, BSZipSink sink, void *context);
void BSZipInflaterFree(BSZipInflater *inflater);

// Yerel zip'teki bir kaydın açılmış verisini baştan sona sink'e verir.
// 0: tamamı verildi, 1: sink durdurdu, -1: hata.
int BSZipStream(BSZipArchive *zip, const BSZipEntry *entry, BSZipSink sink, void *context);

// Deflate akışının sadece sonunu açma (başı olmadan). in: sıkıştırılmış verinin son kısmı (akışın sonuna kadar).
// İlk searchBytes içinde geçerli bir blok başı aranır ve oradan akışın sonuna kadar açılır.
// Başlangıçtan önceki (bilinmeyen) veriye yapılan geri başvurular fill baytı olarak çıkar: farklı fill ile
// iki kez açıp karşılaştırmak, hangi baytların kesin olduğunu gösterir. Açılan uzunluğu döner; -1: bulunamadı.
int64_t BSZipInflateTail(const uint8_t *in, size_t inLen, size_t searchBytes, uint8_t fill, size_t maxOut, uint64_t *startBit, uint8_t **out);
// Belli bir bit konumundan akışın sonuna kadar açar (yukarıdakiyle aynı kurallar).
int64_t BSZipInflateFromBit(const uint8_t *in, size_t inLen, uint64_t bit, uint8_t fill, size_t maxOut, uint8_t **out);

#endif /* BSZIPREADER_H */
