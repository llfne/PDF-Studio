#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d "$PWD/build/fixtures/studio16.XXXXXXXX")
echo "Studio16 fixtures: $work"
"${PYTHON:-python3}" Tests/workspace.py "$work" prepare
xcrun swiftc -D VIEW_TEST -swift-version 5 -target arm64-apple-macos13.0 -module-cache-path build/modules Sources/*.swift Tests/Views.swift Tests/Studio16.swift -o build/viewtest
build/viewtest "$work"
"${PYTHON:-python3}" Tests/studio16.py "$work"
