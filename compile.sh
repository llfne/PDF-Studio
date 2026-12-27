#!/bin/bash
set -eu
cd "$(dirname "$0")"
bash office-engine.sh
mkdir -p build/modules build/Products.noindex
# Keep the development binary's auxiliary executables and libraries discoverable.
for dir in MacOS Frameworks Resources Helpers; do
  ln -sfn "../$dir" "build/Products.noindex/$dir"
done
xcrun swiftc -swift-version 5 -target arm64-apple-macos13.0 -module-cache-path build/modules -O -whole-module-optimization Sources/*.swift -o build/Products.noindex/PDFStudio
