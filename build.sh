#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
if [[ -z ${PYTHON:-} && -x build/test-python ]]; then
  export PYTHON="$PWD/build/test-python"
fi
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
mkdir -p dist/Archive.noindex build/Products.noindex
stage=$(mktemp -d "$PWD/build/Products.noindex/package.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
app="$stage/PDF Studio.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/"
mkdir -p "$app/Contents/Frameworks"
cp Vendor/Media/*.dylib Vendor/FontRuntime/lib/* "$app/Contents/Frameworks/"
cp build/Resources/FontPlan.zip "$app/Contents/Resources/"
cp build/Products.noindex/PDFStudio build/MacOS/FontEngine build/MacOS/PDFEngine "$app/Contents/MacOS/"
cp -R Resources/. "$app/Contents/Resources/"
mkdir -p "$app/Contents/Helpers"
renderer="$app/Contents/Helpers/LibreOffice.app"
/usr/bin/ditto build/Helpers/LibreOffice.app "$renderer"
# Never sign --deep here. Keep the publisher's nested code intact.
bash office-engine.sh --check "$renderer"
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
codesign --force --sign - "$app/Contents/MacOS/FontEngine"
codesign --force --sign - "$app/Contents/MacOS/PDFEngine"
codesign --force --sign - "$app"
codesign --verify --deep --strict --verbose=2 "$app"
name="PDF-Studio-$version-arm64.dmg"
"$py" -m dmgbuild -s Design/dmg.py -D "app=$app" "PDF Studio $version" "$stage/$name"
hdiutil verify "$stage/$name"
sum="SHA256SUMS-$version.txt"
(cd "$stage" && shasum -a 256 "$name" > "$sum")
# Publish only the image and its checksum. Keep previous releases out of Spotlight.
archive=
for old in dist/PDF-Studio-*-arm64.dmg; do
  [[ -f "$old" ]] || continue
  if [[ -z "$archive" ]]; then
    archive=$(mktemp -d "dist/Archive.noindex/$(date +%Y%m%d-%H%M%S).XXXXXXXX")
  fi
  prev=${old#dist/PDF-Studio-}
  checksum="dist/SHA256SUMS-${prev%-arm64.dmg}.txt"
  mv "$old" "$archive/"
  if [[ -f "$checksum" ]]; then mv "$checksum" "$archive/"; fi
done
mv "$stage/$name" "$stage/$sum" dist/
if [[ -f .pdfstudio-auto-install && ! -L .pdfstudio-auto-install ]] &&
   [[ $(cat .pdfstudio-auto-install) == app.local.pdfstudio.arm64 ]]; then
  ./Tests/standalone.sh --install-local
fi
