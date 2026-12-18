#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build/MacOS build/Frameworks build/Resources
shasum -a 256 -c Vendor/Media.sha256
shasum -a 256 --quiet -c Vendor/Fonts.sha256
cp Vendor/Media/*.dylib build/Frameworks/
cp -R Resources/Maps build/Resources/
xcrun clang++ -O2 -std=c++20 -fobjc-arc -target arm64-apple-macos13.0 -IVendor/include Engine/main.mm Vendor/jbig2enc/jbig2arith.cc Vendor/libqpdf.a Vendor/libjpeg.a -lz -framework Foundation -framework CoreText -framework CoreGraphics -framework ImageIO Vendor/Media/libpdfium.dylib Vendor/Media/libtiff.6.dylib -Wl,-rpath,@executable_path/../Frameworks -o build/MacOS/PDFEngine
ln -sf MacOS/PDFEngine build/PDFEngine
