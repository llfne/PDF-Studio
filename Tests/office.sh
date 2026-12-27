#!/bin/bash
# Optional layout integration test. Use the bundled engine from the source build.
set -euo pipefail
cd "$(dirname "$0")/.."
python="${PYTHON:-python3}"
if [[ -z ${PYTHON:-} && -x build/test-python ]]; then python="$PWD/build/test-python"; fi
test -x build/MacOS/PDFEngine || { echo "Build PDFEngine before running this test." >&2; exit 1; }
work=$(mktemp -d "$PWD/build/office.XXXXXXXX")
trap 'rm -rf "$work"' EXIT
for dir in MacOS Frameworks Resources; do ln -s "../$dir" "$work/$dir"; done
xcrun swiftc -swift-version 5 -target arm64-apple-macos13.0 -module-cache-path "$work/modules" \
    Sources/{Geometry,WorkspaceOptions,NotePaper,Recovery,Document,Exchange,Media,Preview,Office,Studio,History}.swift \
    Tests/OfficeImport.swift -o "$work/office-test"
mkdir "$work/tmp"
export TMPDIR="$work/tmp"
mkdir "$work/home"
"$work/office-test" --missing
ln -s ../Helpers "$work/Helpers"
export CFFIXED_USER_HOME="$work/home" HOME="$work/home"
app=$("$work/office-test" --renderer)
[[ "$app" == "$work/Helpers/LibreOffice.app" ]]
bash office-engine.sh --check "$app"
"$python" Tests/office.py "$work" prepare "$app"
"$work/office-test" "$work"
"$python" Tests/office.py "$work" verify
