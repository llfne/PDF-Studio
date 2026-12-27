#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
mode=${1:-}
case "$mode" in
  ''|--source|--install-local) ;;
  *) echo "Usage: $0 [--source|--install-local]" >&2; exit 2 ;;
esac
mkdir -p build/Products.noindex build/modules
work=$(mktemp -d "$root/build/Products.noindex/check.XXXXXXXX")
mount="$work/image"
mounted=false
lsregister=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
cleanup() {
  cd "$root"
  if $mounted; then hdiutil detach "$mount" >/dev/null || return 1; fi
  if [[ -d "$work/PDF Studio.app" ]]; then
    "$lsregister" -u "$work/PDF Studio.app" >/dev/null 2>&1 || true
  fi
  rm -rf "$work"
}
trap cleanup EXIT
if [[ $mode == --source ]]; then
  contents="$PWD/build/Products.noindex"
  bins=("$contents/PDFStudio" "$contents/MacOS/PDFEngine" "$contents/MacOS/FontEngine")
  cp Resources/山海手记.pdf "$work/source.pdf"
else
  echo "Isolated copy: $work"
  version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
  name="PDF-Studio-$version-arm64.dmg"
  dmg="$root/dist/$name"
  if [[ "$(cd dist && shasum -a 256 "$name")" != "$(awk -v name="$name" '$2 == name' "dist/SHA256SUMS-$version.txt")" || ! -s "$dmg" ]]; then
    echo "DMG checksum mismatch: $name" >&2
    exit 1
  fi
  mkdir "$mount"
  hdiutil verify "$dmg" >/dev/null
  hdiutil attach -readonly -nobrowse -mountpoint "$mount" "$dmg" >/dev/null
  mounted=true
  test "$(readlink "$mount/Applications")" = /Applications
  test -s "$mount/.DS_Store"
  /usr/bin/ditto "$mount/PDF Studio.app" "$work/PDF Studio.app"
  contents="$work/PDF Studio.app/Contents"
  diff --no-dereference -qr "$mount/PDF Studio.app/Contents" "$contents"
  hdiutil detach "$mount" >/dev/null
  mounted=false
  cmp Info.plist "$contents/Info.plist"
  /usr/bin/codesign --verify --deep --strict --verbose=2 "$work/PDF Studio.app"
  echo "PASS: read-only DMG mount, Applications alias, copy, detach and bundle comparison"
  xcrun swift -module-cache-path build/modules Tests/Launch.swift "$work"
  bins=("$contents"/MacOS/*)
  cp "$contents/Resources/山海手记.pdf" "$work/source.pdf"
fi
# The nested application is checked as one signed unit, not thousands of per-file commands.
renderer="$contents/Helpers/LibreOffice.app"
bash office-engine.sh --check "$renderer"
[[ $(lipo -archs "$renderer/Contents/MacOS/soffice") == arm64 ]]
xcrun vtool -show-build "$renderer/Contents/MacOS/soffice" | awk '/minos/ {if ($2+0<=13) ok=1} END{exit !ok}'
echo "PASS: bundled LibreOffice upstream code signature, licenses, architecture and deployment target"
if [[ $mode == --source ]]; then binary="$contents/PDFStudio"; else binary="$contents/MacOS/PDFStudio"; fi
"${PYTHON:-python3}" Tests/bundled_office.py "$binary" "$work"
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
echo "PASS: PDF Studio executables and bundled libraries are arm64 and target macOS 13 or earlier, dependencies resolved"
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
if [[ $mode == --install-local ]]; then
  cd "$root"
  xcrun swift -module-cache-path build/modules Design/InstallLocal.swift "$work/PDF Studio.app"
  "$lsregister" -f "/Applications/PDF Studio.app" || echo "Could not refresh Launch Services" >&2
fi
