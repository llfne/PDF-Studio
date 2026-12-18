#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/modules
swiftc -module-cache-path build/modules Sources/Geometry.swift Tests/GeometryTests.swift -o build/unit
build/unit
app="dist/PDF Studio.app/Contents"
mkdir -p build/MacOS build/Frameworks build/Resources
cp "$app/MacOS/PDFEngine" "$app/MacOS/FontEngine" build/MacOS/
cp -R "$app/Frameworks/." build/Frameworks/
cp -R "$app/Resources/." build/Resources/
ln -sf MacOS/PDFEngine build/PDFEngine
"${PYTHON:-python3}" Tests/engine.py build/PDFEngine
"${PYTHON:-python3}" Tests/complex.py build/PDFEngine
"${PYTHON:-python3}" Tests/volume.py build/PDFEngine
"${PYTHON:-python3}" Tests/advanced.py build/PDFEngine
swiftc -module-cache-path build/modules Sources/{Geometry,Document,Exchange,Media,Preview,Studio}.swift Tests/PreviewTests.swift -o build/previewtest
build/previewtest
bash Tests/standalone.sh
bash Tests/features.sh | tee build/features.log
"${PYTHON:-python3}" Tests/verify.py build/features.log
