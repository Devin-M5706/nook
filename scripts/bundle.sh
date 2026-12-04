#!/usr/bin/env bash
# Build Nook.app from the SwiftPM executable. Works with Command Line Tools alone
# (no Xcode needed). Output: dist/Nook.app and dist/Nook.zip
set -euo pipefail

cd "$(dirname "$0")/.."
CONFIG="${1:-release}"

swift build -c "$CONFIG" --product Nook
BIN="$(swift build -c "$CONFIG" --show-bin-path)/Nook"

APP="dist/Nook.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/Nook"
cp Support/Info.plist "$APP/Contents/Info.plist"
if [ -f Support/AppIcon.icns ]; then
  cp Support/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
  PLIST="$APP/Contents/Info.plist"
  /usr/libexec/PlistBuddy -c "Set :CFBundleIconFile AppIcon" "$PLIST" 2>/dev/null \
    || /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$PLIST"
fi

# Version shown in About and Finder, and compared by the in-app updater. Stamped only in
# the built copy, never in Support/Info.plist. CI sets NOOK_VERSION_STAMP; local builds use
# the nearest tag. A shallow clone without tags keeps whatever Support/Info.plist says.
VERSION_STAMP="${NOOK_VERSION_STAMP:-}"
if [ -z "$VERSION_STAMP" ]; then
  VERSION_STAMP="$(git describe --tags --abbrev=0 2>/dev/null || true)"
  VERSION_STAMP="${VERSION_STAMP#v}"
fi
if [ -n "$VERSION_STAMP" ]; then
  /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION_STAMP" "$APP/Contents/Info.plist"
fi

# Ad-hoc signature: free, and enough for the Automation (Apple Events) permission
# prompt to remember its answer across launches of the same build.
codesign --force --deep --sign - --entitlements Support/Nook.entitlements "$APP"

(cd dist && rm -f Nook.zip && ditto -c -k --keepParent Nook.app Nook.zip)
echo "Built $APP"
