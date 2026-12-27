#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/modules
: >build/passed.sha256
swiftc -module-cache-path build/modules Sources/{Geometry,WorkspaceOptions,NotePaper,Recovery,History,Document,Office,Studio,Media,Preview,Exchange}.swift Tests/GeometryTests.swift -o build/unit
build/unit
# Test the working tree, never the engines from a previous release.
bash engine.sh
bash font-engine.sh
bash compile.sh
bash Tests/build-state.sh >build/testing.sha256
"${PYTHON:-python3}" Tests/engine.py build/PDFEngine
"${PYTHON:-python3}" Tests/complex.py build/PDFEngine
"${PYTHON:-python3}" Tests/volume.py build/PDFEngine
"${PYTHON:-python3}" Tests/advanced.py build/PDFEngine
swiftc -module-cache-path build/modules Sources/{Geometry,WorkspaceOptions,NotePaper,Recovery,Document,Exchange,Media,Preview,Office,Studio,History}.swift Tests/PreviewTests.swift -o build/previewtest
build/previewtest

bash Tests/features.sh | tee build/features.log
"${PYTHON:-python3}" Tests/verify.py build/features.log
bash Tests/workspace.sh
bash Tests/views.sh
"${PYTHON:-python3}" Tests/mcp_protocol.py build/Products.noindex/PDFStudio build/viewtest
bash Tests/standalone.sh --source
bash Tests/build-state.sh | cmp - build/testing.sha256
cp build/testing.sha256 build/passed.sha256
