#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
zip="$PWD/dist/PDF Studio-1.2.0-arm64.zip"
work=$(mktemp -d /private/tmp/PDFStudio.XXXXXXXX)
echo "Isolated copy: $work"
/usr/bin/ditto -x -k "$zip" "$work"
cd "$work"
app="$work/PDF Studio.app"
/usr/bin/codesign --verify --deep --strict --verbose=2 "$app"
for bin in "$app"/Contents/MacOS/* "$app"/Contents/Frameworks/*; do
  [[ $(lipo -archs "$bin") == arm64 ]]
  xcrun vtool -show-build "$bin" | awk '/minos/ {if ($2+0<=13) ok=1} END{exit !ok}'
  while read -r dep; do
    case "$dep" in
      /System/Library/*|/usr/lib/*) ;;
      @rpath/*|@loader_path/*) test -f "$app/Contents/Frameworks/$(basename "$dep")" ;;
      *) echo "Unbundled dependency $dep";exit 1;;
    esac
  done < <(otool -L "$bin" | awk 'NR>1 {print $1}')
done
echo "PASS: all executables and bundled libraries are arm64 and target macOS 13 or earlier, dependencies resolved"
cp "$app/Contents/Resources/山海手记.pdf" source.pdf
engine="$app/Contents/MacOS/PDFEngine"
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
