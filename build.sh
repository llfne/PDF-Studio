#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ "${1:-}" != --package-only ]]; then
  bash Tests/test.sh
fi
if ! bash Tests/build-state.sh | cmp -s - build/passed.sha256; then
  echo '程序或测试已变更，请先通过 bash Tests/test.sh' >&2
  exit 1
fi
export PYTHONPATH="$PWD/build/dmgtools${PYTHONPATH:+:$PYTHONPATH}"
py="${PYTHON:-python3}"
"$py" -c 'import dmgbuild'
xcrun swift -module-cache-path build/modules Design/installer.swift
mkdir -p dist/Archive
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
name="PDF-Studio-$version-arm64.dmg"
"$py" -m dmgbuild -s Design/dmg.py -D "app=$app" "PDF Studio $version" "$stage/$name"
hdiutil verify "$stage/$name"
stamp=$(date +%Y%m%d-%H%M%S)
if [ -d "dist/PDF Studio.app" ]; then
  previous=$(plutil -extract CFBundleShortVersionString raw "dist/PDF Studio.app/Contents/Info.plist")
  mv "dist/PDF Studio.app" "dist/Archive/PDF Studio-$previous-$stamp.app"
fi
if [[ -f dist/"$name" ]]; then mv "dist/$name" "dist/Archive/$stamp-$name"; fi
mv "$app" dist/
mv "$stage/$name" dist/
(cd dist && shasum -a 256 "$name" > SHA256SUMS-"${version}".txt)
