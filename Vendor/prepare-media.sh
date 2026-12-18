#!/bin/bash
# Refresh only with reviewed arm64 wheels, never at application launch.
set -euo pipefail
cd "$(dirname "$0")/.."
site=$1
mkdir -p Vendor/Media Resources/Licenses/PDFium Resources/Maps
cp "$site"/pypdfium2_raw/libpdfium.dylib Vendor/Media/
cp "$site"/pypdfium2-5.13.0.dist-info/licenses/data/darwin_arm64/BUILD_LICENSES/* Resources/Licenses/PDFium/
cp "$site"/PIL/.dylibs/lib{tiff.6,lzma.5,jpeg.62.4.0,z.1.3.1.zlib-ng}.dylib Vendor/Media/
cp "$site"/pillow-13.0.0.dist-info/licenses/LICENSE Resources/Licenses/Pillow-components.txt
cp "$site"/pdfminer_six-20251230.dist-info/licenses/LICENSE Resources/Licenses/pdfminer-six.txt
cp "$site"/pdfminer/cmap/to-unicode-Adobe*.json.gz Resources/Maps/
cp "$site"/pdfminer/cmap/*-[HV].json.gz Resources/Maps/
for file in Vendor/Media/*.dylib; do
  test "$(lipo -archs "$file")" = arm64
  install_name_tool -id "@rpath/$(basename "$file")" "$file"
  codesign --force --sign - "$file"
done
shasum -a 256 Vendor/Media/*.dylib > Vendor/Media.sha256
