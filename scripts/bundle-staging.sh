#!/usr/bin/env bash
# Build "Nook Staging.app": the current branch as a release build that runs beside the
# installed Nook without touching it. Output: dist/Nook Staging.app
#
#   - its own bundle ID (io.github.devin-m5706.nook.staging), so settings, macOS
#     permissions and login-item state are separate from the real app
#   - NookStaging=true in Info.plist, which turns off automatic update checks, so it
#     can't replace itself with the latest main release
#   - version suffixed "-staging" so About says what it is
#
# Quit the installed Nook before opening it: two apps can't both own the notch.
# Optional: put Google OAuth values in Support/staging.plist (gitignored) with the keys
# NookGoogleClientID / NookGoogleClientSecret / NookGoogleQuotaProject to test sign-in
# without editing Support/Info.plist.
set -euo pipefail

cd "$(dirname "$0")/.."

./scripts/bundle.sh release >/dev/null

APP="dist/Nook Staging.app"
rm -rf "$APP"
cp -R dist/Nook.app "$APP"
PLIST="$APP/Contents/Info.plist"
PB=/usr/libexec/PlistBuddy

$PB -c "Set :CFBundleIdentifier io.github.devin-m5706.nook.staging" "$PLIST"
$PB -c "Set :CFBundleName Nook Staging" "$PLIST"
$PB -c "Set :CFBundleDisplayName Nook Staging" "$PLIST"
$PB -c "Add :NookStaging bool true" "$PLIST"
VERSION="$($PB -c "Print :CFBundleShortVersionString" "$PLIST")"
$PB -c "Set :CFBundleShortVersionString ${VERSION}-staging" "$PLIST"

if [ -f Support/staging.plist ]; then
  for key in NookGoogleClientID NookGoogleClientSecret NookGoogleQuotaProject; do
    value="$($PB -c "Print :$key" Support/staging.plist 2>/dev/null || true)"
    [ -n "$value" ] && $PB -c "Set :$key $value" "$PLIST"
  done
fi

codesign --force --deep --sign - --entitlements Support/Nook.entitlements "$APP"
echo "Built $APP ($(git rev-parse --short HEAD), version ${VERSION}-staging)"
