#!/bin/sh
# BaklavaStore paketleme betiği (TrollStore Lite olan cihazda, NewTerm'de çalıştır).
# Nyxian'ın verdiği .ipa'yı (ya da .app klasörünü) entitlement'larla imzalar ve .tipa yapar.
#
# Kullanım:
#   sh package.sh BaklavaStore.ipa
#   sh package.sh /yol/Payload/BaklavaStore.app
# Çıktı: bu betiğin yanında BaklavaStore.tipa

set -e

INPUT="$1"
HERE="$(cd "$(dirname "$0")" && pwd)"
ENT="$HERE/entitlements.plist"
OUT="$HERE/BaklavaStore.tipa"

if [ -z "$INPUT" ] || [ ! -e "$INPUT" ]; then
	echo "Hata: .ipa dosyasının ya da .app klasörünün yolunu ver. Örnek:"
	echo "  sh package.sh BaklavaStore.ipa"
	exit 1
fi
[ -f "$ENT" ] || { echo "Hata: entitlements.plist bu betiğin yanında olmalı."; exit 1; }

command -v ldid  >/dev/null 2>&1 || { echo "Hata: ldid yok. Sileo/Zebra'dan 'ldid' paketini kur."; exit 1; }
command -v zip   >/dev/null 2>&1 || { echo "Hata: zip yok. Sileo/Zebra'dan 'zip' paketini kur."; exit 1; }

WORK="$(mktemp -d)"
mkdir -p "$WORK/Payload"

case "$INPUT" in
	*.ipa|*.tipa|*.zip)
		command -v unzip >/dev/null 2>&1 || { echo "Hata: unzip yok. Sileo/Zebra'dan 'unzip' paketini kur."; exit 1; }
		echo "[1/4] .ipa açılıyor"
		unzip -q "$INPUT" -d "$WORK"
		;;
	*)
		echo "[1/4] .app kopyalanıyor"
		cp -R "$INPUT" "$WORK/Payload/"
		;;
esac

APP="$(ls -d "$WORK"/Payload/*.app 2>/dev/null | head -n 1)"
[ -n "$APP" ] || { echo "Hata: Payload içinde .app bulunamadı."; rm -rf "$WORK"; exit 1; }

EXEC="$(basename "$APP" .app)"
if command -v plutil >/dev/null 2>&1; then
	E="$(plutil -key CFBundleExecutable "$APP/Info.plist" 2>/dev/null || true)"
	[ -n "$E" ] && EXEC="$E"
fi
[ -f "$APP/$EXEC" ] || { echo "Hata: çalıştırılabilir dosya yok: $APP/$EXEC"; rm -rf "$WORK"; exit 1; }

echo "[2/4] Eski imza kaldırılıyor"
rm -rf "$APP/_CodeSignature" "$APP/embedded.mobileprovision"

echo "[3/4] Entitlement'lar ekleniyor"
ldid -S"$ENT" "$APP/$EXEC"

echo "[4/4] .tipa oluşturuluyor"
rm -f "$OUT"
(cd "$WORK" && zip -qr "$OUT" Payload)
rm -rf "$WORK"

echo "Bitti: $OUT"
echo "Filza'da dosyaya dokun -> TrollStore Lite ile aç -> Install."
