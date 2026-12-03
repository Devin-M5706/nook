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

# Ad-hoc signature: free, and enough for the Automation (Apple Events) permission
# prompt to remember its answer across launches of the same build.
codesign --force --deep --sign - --entitlements Support/Nook.entitlements "$APP"

(cd dist && rm -f Nook.zip && ditto -c -k --keepParent Nook.app Nook.zip)
echo "Built $APP"
