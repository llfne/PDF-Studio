#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p build/MacOS build/Frameworks build/Resources
cp Vendor/FontRuntime/lib/* build/Frameworks/
cp Resources/*.zip build/Resources/
zip -qj build/Resources/FontPlan.zip Engine/FontPlan.py
xcrun clang -O2 -target arm64-apple-macos13.0 -IVendor/FontRuntime/include Engine/FontEngine.c Vendor/FontRuntime/lib/libpython3.12.dylib -Wl,-rpath,@executable_path/../Frameworks -o build/MacOS/FontEngine
