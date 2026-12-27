#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
work=$(mktemp -d "$PWD/build/fixtures/workspace.XXXXXXXX")
echo "Workspace fixtures: $work"
"${PYTHON:-python3}" Tests/workspace.py "$work" prepare
xcrun swiftc -swift-version 5 -target arm64-apple-macos13.0 -module-cache-path build/modules Sources/{Geometry,WorkspaceOptions,NotePaper,Recovery,Document,Exchange,Media,Preview,Office,Studio,History,Stationery,Processing,PageGrid}.swift Tests/Workspace.swift -o build/workspacetest
build/workspacetest "$work"
"${PYTHON:-python3}" Tests/workspace.py "$work" verify
"${PYTHON:-python3}" Tests/studio15.py "$work" prepare
xcrun swiftc -swift-version 5 -target arm64-apple-macos13.0 -module-cache-path build/modules Sources/{Geometry,WorkspaceOptions,NotePaper,Recovery,Document,Exchange,Media,Preview,Office,Studio,History,Processing,Deskew,ScanLab,Markup}.swift Tests/Studio15.swift -o build/studio15test
build/studio15test "$work"
"${PYTHON:-python3}" Tests/studio15.py "$work" verify
