#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
xcrun swiftc -D VIEW_TEST -swift-version 5 -target arm64-apple-macos13.0 -module-cache-path build/modules Sources/*.swift Tests/Views.swift -o build/viewtest
build/viewtest
