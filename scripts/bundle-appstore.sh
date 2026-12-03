#!/usr/bin/env bash
# Build the Mac App Store edition of Nook: sandboxed, universal (Apple Silicon + Intel),
# with the private-API features compiled out (-DAPP_STORE). Works with Command Line Tools.
#
#   scripts/bundle-appstore.sh <version> <build-number>        e.g. 1.0.0 3
#
# Optional environment:
#   NOOK_ICON            .icns to use (default Support/AppIcon.icns)
#   NOOK_PROFILE         Mac App Store provisioning profile (.provisionprofile) to embed
#   NOOK_APP_IDENTITY    e.g. "Apple Distribution: Your Name (TEAMID)"
#   NOOK_PKG_IDENTITY    e.g. "3rd Party Mac Developer Installer: Your Name (TEAMID)"
#
# Without the identities it signs ad hoc (still sandboxed) so you can run and test the
# App Store edition locally; with them it also writes dist/appstore/Nook.pkg for upload
# with Apple's Transporter app.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:?usage: $0 <version> <build-number>}"
BUILD="${2:?usage: $0 <version> <build-number>}"
ICON="${NOOK_ICON:-Support/AppIcon.icns}"
SCRATCH="${NOOK_SCRATCH:-.build-appstore}"
OUT="dist/appstore"
APP="$OUT/Nook.app"

bins=()
for arch in arm64 x86_64; do
  swift build -c release --product Nook --scratch-path "$SCRATCH/$arch" \
    --triple "$arch-apple-macosx14.0" -Xswiftc -DAPP_STORE
  bins+=("$(swift build -c release --scratch-path "$SCRATCH/$arch" --triple "$arch-apple-macosx14.0" --show-bin-path)/Nook")
done

rm -rf "$OUT"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create "${bins[@]}" -output "$APP/Contents/MacOS/Nook"
cp "$ICON" "$APP/Contents/Resources/AppIcon.icns"
cp Support/AppStore/PrivacyInfo.xcprivacy "$APP/Contents/Resources/PrivacyInfo.xcprivacy"

PLIST="$APP/Contents/Info.plist"
cp Support/Info.plist "$PLIST"
pb() { /usr/libexec/PlistBuddy -c "$1" "$PLIST"; }
set_or_add() { pb "Set :$1 $3" 2>/dev/null || pb "Add :$1 $2 $3"; }
set_or_add CFBundleShortVersionString string "$VERSION"
set_or_add CFBundleVersion string "$BUILD"
set_or_add CFBundleIconFile string AppIcon
set_or_add LSApplicationCategoryType string public.app-category.music
set_or_add ITSAppUsesNonExemptEncryption bool false
set_or_add NSHumanReadableCopyright string "MIT License"

if [ -n "${NOOK_PROFILE:-}" ]; then
  cp "$NOOK_PROFILE" "$APP/Contents/embedded.provisionprofile"
fi

ENT=Support/AppStore/Nook.entitlements
if [ -n "${NOOK_APP_IDENTITY:-}" ]; then
  [ -n "${NOOK_PROFILE:-}" ] || { echo "NOOK_PROFILE is required for an App Store signature" >&2; exit 1; }
  # The App Store needs the team-prefixed application identifier from the profile.
  security cms -D -i "$NOOK_PROFILE" > "$OUT/profile.plist"
  APPID=$(/usr/libexec/PlistBuddy -c "Print :Entitlements:com.apple.application-identifier" "$OUT/profile.plist")
  TEAM=$(/usr/libexec/PlistBuddy -c "Print :Entitlements:com.apple.developer.team-identifier" "$OUT/profile.plist")
  cp "$ENT" "$OUT/signing.entitlements"
  /usr/libexec/PlistBuddy -c "Add :com.apple.application-identifier string $APPID" "$OUT/signing.entitlements"
  /usr/libexec/PlistBuddy -c "Add :com.apple.developer.team-identifier string $TEAM" "$OUT/signing.entitlements"
  codesign --force --options runtime --timestamp --sign "$NOOK_APP_IDENTITY" \
    --entitlements "$OUT/signing.entitlements" "$APP"
  rm -f "$OUT/profile.plist"
else
  codesign --force --sign - --entitlements "$ENT" "$APP"
fi
codesign --verify --strict "$APP"

if [ -n "${NOOK_PKG_IDENTITY:-}" ]; then
  productbuild --component "$APP" /Applications --sign "$NOOK_PKG_IDENTITY" "$OUT/Nook.pkg"
  echo "Built $OUT/Nook.pkg (upload it with Transporter)"
else
  echo "Built $APP (ad-hoc signed, sandboxed: for local testing only)"
fi
