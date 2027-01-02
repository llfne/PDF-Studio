#!/bin/bash
# Rebuild the mobile qpdf/IJG archives from the same pinned releases as the Mac.
# Requires Apple Silicon, full Xcode and cmake 3.31 on PATH.
set -euo pipefail
cd "$(dirname "$0")/../../.."
root="$PWD"
mkdir -p build
work="$(mktemp -d "$root/build/qpdf-mobile.XXXXXXXX")"
cd "$work"
curl -fsSL --retry 2 -o jpeg.tar.gz https://www.ijg.org/files/jpegsrc.v9f.tar.gz
curl -fsSL --retry 2 -o qpdf.tar.gz https://github.com/qpdf/qpdf/releases/download/v12.4.3/qpdf-12.4.3.tar.gz
shasum -a 256 -c <<'HASHES'
04705c110cb2469caa79fb71fba3d7bf834914706e9641a4589485c1f832565b  jpeg.tar.gz
c65364f01a47bdbbe3347288fcb47974138192b780827ef815fc677429733563  qpdf.tar.gz
HASHES
tar xzf jpeg.tar.gz
tar xzf qpdf.tar.gz
cmake="${CMAKE:-cmake}"
for sdk in iphoneos iphonesimulator; do
  target=arm64-apple-ios16.0
  if [[ $sdk == iphonesimulator ]]; then target="$target-simulator"; fi
  sysroot=$(xcrun --sdk "$sdk" --show-sdk-path)
  jpeg="$PWD/jpeg-$sdk"
  if [[ ! -d $jpeg ]]; then cp -R jpeg-9f "$jpeg"; fi
  if [[ ! -f "$jpeg/.libs/libjpeg.a" ]]; then
    (cd "$jpeg"; ./configure --host=aarch64-apple-darwin --disable-shared --enable-static CC=clang CFLAGS="-O2 -target $target -isysroot $sysroot"; make -j5 libjpeg.la)
  fi
  "$cmake" -S qpdf-12.4.3 -B "$sdk" -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_MACOSX_BUNDLE=OFF -DCMAKE_OSX_SYSROOT="$sysroot" -DCMAKE_OSX_DEPLOYMENT_TARGET=16.0 -DCMAKE_OSX_ARCHITECTURES=arm64 -DCMAKE_TRY_COMPILE_TARGET_TYPE=STATIC_LIBRARY     -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DREQUIRE_CRYPTO_NATIVE=ON -DUSE_IMPLICIT_CRYPTO=OFF     -DLIBJPEG_H_PATH="$jpeg" -DLIBJPEG_LIB_PATH="$jpeg/.libs/libjpeg.a" -DBUILD_DOC=OFF -DCMAKE_DISABLE_FIND_PACKAGE_PkgConfig=TRUE
  "$cmake" --build "$sdk" --target libqpdf -j5
  libtool -static -o "$sdk/libIsland.a" "$sdk/libqpdf/libqpdf.a" "$jpeg/.libs/libjpeg.a"
done
for sdk in iphoneos iphonesimulator; do
    mkdir -p "$root/Mobile/Vendor/PDFCore/$sdk"
    cp "$sdk/libIsland.a" "$root/Mobile/Vendor/PDFCore/$sdk/"
done
cd "$root/Mobile/Vendor/PDFCore"
shasum -a 256 */libIsland.a > SHA256SUMS
