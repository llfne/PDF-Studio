#!/bin/bash
# Optional reproducible dependency build. Normal application builds use the checked-in libraries.
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
mkdir -p build
work=$(mktemp -d "$root/build/dependencies.XXXXXXXX")
cd "$work"
test "$(uname -m)" = arm64
export MACOSX_DEPLOYMENT_TARGET=13.0
curl -fsSL --retry 2 -o jpeg.tar.gz https://www.ijg.org/files/jpegsrc.v9f.tar.gz
curl -fsSL --retry 2 -o qpdf.tar.gz https://github.com/qpdf/qpdf/releases/download/v12.4.3/qpdf-12.4.3.tar.gz
shasum -a 256 -c <<'HASHES'
04705c110cb2469caa79fb71fba3d7bf834914706e9641a4589485c1f832565b  jpeg.tar.gz
c65364f01a47bdbbe3347288fcb47974138192b780827ef815fc677429733563  qpdf.tar.gz
HASHES
tar xzf jpeg.tar.gz
tar xzf qpdf.tar.gz
(cd jpeg-9f && ./configure --disable-shared --enable-static CC=clang && make -j6 libjpeg.la)
cmake -S qpdf-12.4.3 -B engine -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0 -DCMAKE_OSX_ARCHITECTURES=arm64 \
    -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DREQUIRE_CRYPTO_NATIVE=ON -DUSE_IMPLICIT_CRYPTO=OFF \
    -DLIBJPEG_H_PATH="$PWD/jpeg-9f" -DLIBJPEG_LIB_PATH="$PWD/jpeg-9f/.libs/libjpeg.a" -DBUILD_DOC=OFF
cmake --build engine --target libqpdf -j6
cp engine/libqpdf/libqpdf.a "$root/Vendor/"
xcrun strip -S -o "$root/Vendor/libjpeg.a" jpeg-9f/.libs/libjpeg.a
cp -R qpdf-12.4.3/include/qpdf "$root/Vendor/include/"
