#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/modules
swiftc -module-cache-path build/modules Sources/{Geometry,NotePaper,Recovery,History,Document,Studio,Media,Preview,Exchange}.swift Tests/GeometryTests.swift -o build/unit
build/unit
# Test the working tree, never the engines from a previous release.
bash engine.sh
bash font-engine.sh
bash compile.sh
"${PYTHON:-python3}" Tests/engine.py build/PDFEngine
"${PYTHON:-python3}" Tests/complex.py build/PDFEngine
"${PYTHON:-python3}" Tests/volume.py build/PDFEngine
"${PYTHON:-python3}" Tests/advanced.py build/PDFEngine
swiftc -module-cache-path build/modules Sources/{Geometry,NotePaper,Recovery,Document,Exchange,Media,Preview,Studio,History}.swift Tests/PreviewTests.swift -o build/previewtest
build/previewtest

bash Tests/features.sh | tee build/features.log
"${PYTHON:-python3}" Tests/verify.py build/features.log
bash Tests/workspace.sh
bash Tests/views.sh
bash Tests/standalone.sh --source
