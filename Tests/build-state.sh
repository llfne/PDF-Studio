#!/bin/bash
# Fingerprint inputs and executables together. A stale build must never be packaged.
set -euo pipefail
cd "$(dirname "$0")/.."
{
  find Sources Engine Vendor Resources Tests -type f ! -name .DS_Store ! -name '*.pyc' ! -name 'source-*.txt' -print
  printf '%s\n' Info.plist build/Products.noindex/PDFStudio build/MacOS/PDFEngine build/MacOS/FontEngine \
    build/Resources/FontPlan.zip compile.sh engine.sh font-engine.sh
} | LC_ALL=C sort | tr '\n' '\0' | xargs -0 shasum -a 256 | shasum -a 256
