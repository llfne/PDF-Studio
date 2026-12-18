#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ "${1:-}" != --package-only ]]; then
  bash engine.sh
  bash font-engine.sh
  bash compile.sh
fi
mkdir -p dist
stage=$(mktemp -d "$PWD/build/package.XXXXXXXX")
app="$stage/PDF Studio.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
mkdir -p "$app/Contents/Frameworks"
cp Vendor/Media/*.dylib Vendor/FontRuntime/lib/* "$app/Contents/Frameworks/"
cp build/Resources/FontPlan.zip "$app/Contents/Resources/"
cp build/PDFStudio build/MacOS/FontEngine build/MacOS/PDFEngine "$app/Contents/MacOS/"
cp -R Resources/. "$app/Contents/Resources/"
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
codesign --force --sign - "$app/Contents/MacOS/FontEngine"
codesign --force --sign - "$app/Contents/MacOS/PDFEngine"
codesign --force --sign - "$app"
codesign --verify --deep --strict --verbose=2 "$app"
ditto -c -k --keepParent "$app" "$stage/PDF Studio-$version-arm64.zip"
if [ -d "dist/PDF Studio.app" ]; then mv "dist/PDF Studio.app" "$stage/Previous.app"; fi
mv "$app" dist/
mv "$stage/PDF Studio-$version-arm64.zip" dist/
