#!/bin/bash
# Build-time only. Preserve the upstream application and signature, including
# the third-party notices, language data and every dependency of soffice.
set -euo pipefail
version=26.8.4
checksum=f12ba7fd6704a3c18b0db57aeccdb6b2e7f5dd324226450866ac2c5ceaf0c5ae
requirement='anchor apple generic and identifier "org.libreoffice.script" and certificate leaf[subject.OU] = "7P5S3ZLCN7" and cdhash H"89c1a420ab3bdc936b4a6ccfd91bd9ef6e346fb5"'
check_renderer() {
  local app="$1"
  [[ -d "$app" && ! -L "$app" && -x "$app/Contents/MacOS/soffice" ]] &&
    [[ -s "$app/Contents/Resources/LICENSE" && -s "$app/Contents/Resources/NOTICE" ]] &&
    [[ $(/usr/bin/plutil -extract CFBundleVersion raw "$app/Contents/Info.plist") == "$version.1" ]] &&
    /usr/bin/codesign --verify --deep --strict -R="$requirement" "$app"
}
if [[ ${1:-} == --check ]]; then
  check_renderer "${2:?Provide path to LibreOffice.app}"
  exit
fi
cd "$(dirname "$0")"
mkdir -p build/Helpers
target="$PWD/build/Helpers/LibreOffice.app"
if check_renderer "$target"; then exit 0; fi
if [[ -e "$target" || -L "$target" ]]; then
  echo 'Unexpected LibreOffice build cache. Move build/Helpers/LibreOffice.app aside and retry.' >&2
  exit 1
fi
work=$(mktemp -d "$PWD/build/office-stage.XXXXXXXX")
mount="$work/volume"
mounted=false
cleanup() {
  if $mounted; then hdiutil detach "$mount" >/dev/null || return 1; fi
  rm -rf "$work"
}
trap cleanup EXIT
stage_renderer() {
  /usr/bin/ditto "$1" "$work/LibreOffice.app"
  check_renderer "$work/LibreOffice.app"
  mv "$work/LibreOffice.app" "$target"
}
# Reuse verified local input without changing it. The end-user app never
# searches any of these locations.
for app in "$HOME/Library/Application Support/PDF Studio/PlugIns/LibreOffice-$version.app" \
           "/Applications/页边屿.app/Contents/Helpers/LibreOffice.app" \
           "/Applications/PDF Studio.app/Contents/Helpers/LibreOffice.app" \
           /Applications/LibreOffice.app "$HOME/Applications/LibreOffice.app"; do
  if check_renderer "$app"; then
    stage_renderer "$app"
    exit 0
  fi
done

disk="$work/LibreOffice.dmg"
path="$version/mac/aarch64/LibreOffice_${version}_MacOS_aarch64.dmg"
for base in https://download.documentfoundation.org/libreoffice/stable \
            https://downloadarchive.documentfoundation.org/libreoffice/old \
            https://mirrors.tuna.tsinghua.edu.cn/libreoffice/libreoffice/stable \
            https://ftp.osuosl.org/pub/tdf/libreoffice/stable; do
  echo "Preparing bundled LibreOffice $version from $base" >&2
  if /usr/bin/curl -q --fail --location --proto '=https' --proto-redir '=https' --connect-timeout 25 \
      --max-filesize 301000000 --max-time 1800 --speed-limit 1024 --speed-time 60 \
      --output "$disk" "$base/$path" && [[ $(shasum -a 256 "$disk" | cut -d' ' -f1) == "$checksum" ]]; then
    mkdir "$mount"
    hdiutil attach -readonly -nobrowse -mountpoint "$mount" "$disk" >/dev/null
    mounted=true
    stage_renderer "$mount/LibreOffice.app"
    exit 0
  fi
done
echo "Failed to acquire verified LibreOffice $version for this build." >&2
exit 1
