#!/bin/bash
set -eu
for name in Review Features Legacy Font MediaTests; do
  swiftc -module-cache-path build/modules Sources/{Geometry,Deskew,Structure,Document,Exchange,BookmarkLogic,Studio,Preview,Media}.swift Tests/"$name".swift -o build/"$name"
  build/"$name"
done
