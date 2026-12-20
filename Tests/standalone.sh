#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
dmg="$PWD/dist/PDF-Studio-$version-arm64.dmg"
work=$(mktemp -d /private/tmp/PDFStudio.XXXXXXXX)
if [[ ${1:-} == --source ]]; then
  contents="$PWD/build"
  bins=("$contents/PDFStudio" "$contents/MacOS/PDFEngine" "$contents/MacOS/FontEngine")
  cp Resources/山海手记.pdf "$work/source.pdf"
else
  echo "Isolated copy: $work"
  mount="$work/image"
  mkdir "$mount"
  hdiutil verify "$dmg" >/dev/null
  hdiutil attach -readonly -nobrowse -mountpoint "$mount" "$dmg" >/dev/null
  trap 'hdiutil detach "$mount" >/dev/null' EXIT
  test "$(readlink "$mount/Applications")" = /Applications
  test -s "$mount/.DS_Store"
  /usr/bin/ditto "$mount/PDF Studio.app" "$work/PDF Studio.app"
  hdiutil detach "$mount" >/dev/null
  trap - EXIT
  diff -qr "dist/PDF Studio.app/Contents" "$work/PDF Studio.app/Contents"
  echo "PASS: read-only DMG mount, Applications alias, copy, detach and bundle comparison"
  xcrun swift -module-cache-path build/modules Tests/Launch.swift "$work"
  contents="$work/PDF Studio.app/Contents"
  /usr/bin/codesign --verify --deep --strict --verbose=2 "$work/PDF Studio.app"
  bins=("$contents"/MacOS/*)
  cp "$contents/Resources/山海手记.pdf" "$work/source.pdf"
fi
cd "$work"
for bin in "${bins[@]}" "$contents"/Frameworks/*; do
  [[ $(lipo -archs "$bin") == arm64 ]]
  xcrun vtool -show-build "$bin" | awk '/minos/ {if ($2+0<=13) ok=1} END{exit !ok}'
  while read -r dep; do
    case "$dep" in
      /System/Library/*|/usr/lib/*) ;;
      @rpath/*|@loader_path/*) test -f "$contents/Frameworks/$(basename "$dep")" ;;
      *) echo "Unbundled dependency $dep";exit 1;;
    esac
  done < <(otool -L "$bin" | awk 'NR>1 {print $1}')
done
echo "PASS: all executables and bundled libraries are arm64 and target macOS 13 or earlier, dependencies resolved"
engine="$contents/MacOS/PDFEngine"
isolated_engine() {
  /usr/bin/env -i PATH='' HOME="$work" TMPDIR="$work" "$engine"
}
echo '{"inputs":[{"path":"source.pdf"}],"output":"result.pdf","boxes":[[-595.2756,0,595.2756,757.70082,0,0,595.2756,841.8898],[],[]]}' | isolated_engine
echo
test -s result.pdf
echo '{"inputs":[{"path":"result.pdf"}]}' | isolated_engine > result.json
cat result.json
echo
grep -q '1190.5512' result.json
echo '{"inputs":[{"path":"result.pdf","range":"2-3"}],"output":"part.pdf","boxes":[[],[]]}' | isolated_engine
echo
test -s part.pdf
echo '{"inputs":[{"path":"part.pdf"},{"path":"result.pdf"}],"output":"merged.pdf","boxes":[[],[],[],[],[]]}' | isolated_engine
echo
test -s merged.pdf
echo "PASS expansion, crop, split and merge with empty PATH"
echo '{"fontFaces":"/System/Library/Fonts/Helvetica.ttc"}' | isolated_engine | grep -q 'Helvetica'
echo "PASS: bundled isolated Python and FontTools under empty PATH"
