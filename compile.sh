#!/bin/bash
set -eu
mkdir -p build/modules
xcrun swiftc -swift-version 5 -target arm64-apple-macos13.0 -module-cache-path build/modules -O -whole-module-optimization Sources/*.swift -o build/PDFStudio
