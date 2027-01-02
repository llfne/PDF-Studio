#!/bin/bash
# Build for physical devices without a signing identity. Sign before installation.
set -euo pipefail
cd "$(dirname "$0")/.."
export LC_ALL=en_US.UTF-8
(cd Mobile/Vendor/PDFCore && shasum -a 256 -c SHA256SUMS)
mkdir -p build dist
derived="$PWD/build/iOS-Release"
stage=$(mktemp -d "$PWD/build/ios-package.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT

xcodebuild -project "Mobile/PDF Studio.xcodeproj" -scheme "PDF Studio" \
  -configuration Release -destination 'generic/platform=iOS' -sdk iphoneos \
  -derivedDataPath "$derived" CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" ARCHS=arm64 ONLY_ACTIVE_ARCH=NO clean build

bundle=PDFStudioMobile.app
mkdir -p "$stage/Payload" "$stage/unpacked"
ditto --norsrc --noextattr --noqtn \
  "$derived/Build/Products/Release-iphoneos/$bundle" "$stage/Payload/$bundle"
(
  cd "$stage"
  # Keep archive ordering and timestamps independent of the build cache.
  export TZ=UTC
  find Payload -exec touch -t 200101010000 {} +
  find Payload -print | LC_ALL=C sort | /usr/bin/zip -Xq app.ipa -@
  /usr/bin/unzip -tq app.ipa
  /usr/bin/unzip -q app.ipa -d unpacked
)

fail() { echo "IPA verification failed: $*" >&2; exit 1; }
app="$stage/unpacked/Payload/$bundle"
info="$app/Info.plist"
exe="$app/PDFStudioMobile"
read_key() { /usr/bin/plutil -extract "$2" raw -o - "$1"; }
check_key() {
  local value
  value=$(read_key "$1" "$2")
  [[ "$value" == "$3" ]] || fail "$2 expected $3, got $value"
}
check_key "$info" CFBundleIdentifier app.llfne.pdfstudio.mobile
check_key "$info" CFBundleExecutable PDFStudioMobile
check_key "$info" CFBundlePackageType APPL
check_key "$info" DTPlatformName iphoneos
check_key "$info" CFBundleSupportedPlatforms.0 iPhoneOS
check_key "$info" MinimumOSVersion 16.0
check_key "$info" UIDeviceFamily 2
check_key "$info" UIDeviceFamily.0 1
check_key "$info" UIDeviceFamily.1 2
version=$(read_key "$info" CFBundleShortVersionString)
[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "invalid marketing version"

[[ -x "$exe" && $(xcrun lipo -archs "$exe") == arm64 ]] || fail "expected arm64 executable"
xcrun vtool -show-build "$exe" > "$stage/platform"
grep -Eq 'platform[[:space:]]+IOS$' "$stage/platform" || fail "expected iOS device platform"
grep -Eq 'minos[[:space:]]+16\.0$' "$stage/platform" || fail "unexpected Mach-O minimum OS"
xcrun otool -l "$exe" > "$stage/load-commands"
if grep -q LC_CODE_SIGNATURE "$stage/load-commands" || codesign -d "$app" 2>/dev/null; then
  fail "unexpected signature"
fi
unexpected=$(find "$app" \( -name _CodeSignature -o -name '*.mobileprovision' -o -name '*.xctest' -o -name '*.dSYM' \) -print)
[[ -z "$unexpected" ]] || fail "$unexpected"
for path in "$app" "$app/ZIPFoundation_ZIPFoundation.bundle"; do
  manifest="$path/PrivacyInfo.xcprivacy"
  plutil -lint "$manifest"
  check_key "$manifest" NSPrivacyTracking false
  key=NSPrivacyAccessedAPITypes.0
  check_key "$manifest" "$key.NSPrivacyAccessedAPIType" NSPrivacyAccessedAPICategoryFileTimestamp
  if [[ "$path" == "$app" ]]; then reason=C617.1; else reason=0A2A.1; fi
  check_key "$manifest" "$key.NSPrivacyAccessedAPITypeReasons.0" "$reason"
done
check_key "$app/PrivacyInfo.xcprivacy" NSPrivacyAccessedAPITypes.1.NSPrivacyAccessedAPIType NSPrivacyAccessedAPICategoryUserDefaults
check_key "$app/PrivacyInfo.xcprivacy" NSPrivacyAccessedAPITypes.1.NSPrivacyAccessedAPITypeReasons.0 CA92.1
check_key "$app/PrivacyInfo.xcprivacy" NSPrivacyAccessedAPITypes.2.NSPrivacyAccessedAPIType NSPrivacyAccessedAPICategoryDiskSpace
check_key "$app/PrivacyInfo.xcprivacy" NSPrivacyAccessedAPITypes.2.NSPrivacyAccessedAPITypeReasons.0 E174.1
cmp Mobile/Vendor/ZIPFoundation/LICENSE "$app/ZIPFoundation-LICENSE.txt"
cmp Mobile/Studio/PDFCore-LICENSE.txt "$app/PDFCore-LICENSE.txt"
cmp Resources/山海手记.pdf "$app/山海手记.pdf"
[[ -s "$app/Assets.car" ]] || fail "missing assets"
name="MarginIsle-$version-iOS-unsigned.ipa"
mv -f "$stage/app.ipa" "dist/$name"
echo "Verified unsigned iPhone + iPad package for iOS 16+, arm64"
(cd dist && shasum -a 256 "$name")
