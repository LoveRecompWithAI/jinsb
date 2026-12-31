#!/usr/bin/env bash
# package_ipa.sh <path/to/jinsb.app> [output_dir]
# Builds an unsigned universal arm64e + arm64e.x1 IPA suitable for sideloading.
set -euo pipefail

APP_IN="${1:?usage: package_ipa.sh <jinsb.app> [output_dir]}"
OUT_DIR="${2:-build}"

if [ ! -d "$APP_IN" ]; then
    echo "error: missing app bundle: $APP_IN" >&2
    exit 1
fi

APP_NAME="$(basename "$APP_IN" .app)"
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_IN/Info.plist" 2>/dev/null || echo '2.2.1')"
mkdir -p "$OUT_DIR"
OUT_DIR_ABS="$(cd "$OUT_DIR" && pwd)"
IPA_OUT="$OUT_DIR_ABS/${APP_NAME}-${VERSION}.ipa"

STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT
mkdir -p "$STAGE/Payload"
cp -R "$APP_IN" "$STAGE/Payload/"

APP_STAGE="$STAGE/Payload/${APP_NAME}.app"
BIN="$APP_STAGE/${APP_NAME}"
rm -rf "$APP_STAGE/_CodeSignature"
rm -f "$APP_STAGE/embedded.mobileprovision"

if [ ! -f "$BIN" ]; then
    echo "error: binary missing in app bundle: $BIN" >&2
    exit 1
fi

strip -S "$BIN" 2>/dev/null || true

# Build dual-slice universal arm64e + arm64e.x1 (subtype 12) binary, matching tools/make_fat.sh
THIN_ARM64E="$STAGE/${APP_NAME}.arm64e"
THIN_X1="$STAGE/${APP_NAME}.x1"
if lipo "$BIN" -verify_arch arm64e 2>/dev/null; then
    lipo "$BIN" -thin arm64e -output "$THIN_ARM64E" 2>/dev/null || cp "$BIN" "$THIN_ARM64E"
else
    cp "$BIN" "$THIN_ARM64E"
fi
cp "$THIN_ARM64E" "$THIN_X1"

python3 - "$THIN_X1" <<'PY'
import struct, sys
p = sys.argv[1]
d = bytearray(open(p, 'rb').read())
assert struct.unpack_from('<II', d, 0) == (0xfeedfacf, 0x100000c), f'unexpected Mach-O header in {p}'
sub = struct.unpack_from('<I', d, 8)[0]
assert (sub & 0xffffff) == 2, f'expected arm64e subtype 2, got {sub & 0xffffff}'
struct.pack_into('<I', d, 8, (sub & 0xff000000) | 12)
open(p, 'wb').write(d)
PY

lipo -create "$THIN_ARM64E" "$THIN_X1" -output "$BIN"
chmod +x "$BIN"

rm -f "$IPA_OUT"
( cd "$STAGE" && zip -qry "$IPA_OUT" Payload )
( cd "$OUT_DIR_ABS" && ln -sf "$(basename "$IPA_OUT")" "${APP_NAME}.ipa" )

echo "==> packaged $IPA_OUT"
lipo -info "$BIN"
otool -hv "$BIN"
