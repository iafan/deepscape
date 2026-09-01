#!/bin/bash
#
# Build, sign (Developer ID), notarize, staple, and package Deepscape for
# distribution. Produces ~/Downloads/Deepscape.zip that opens on any Mac with no
# Gatekeeper prompt.
#
# One-time setup:
#   - A "Developer ID Application" certificate in the login keychain.
#   - A stored notary profile:
#       xcrun notarytool store-credentials "deepscape-notary" \
#         --apple-id <you@example.com> --team-id 6B85G693M7
#     (uses an app-specific password from appleid.apple.com)
#
# Usage: scripts/release.sh
#
set -euo pipefail

export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
NOTARY_PROFILE="deepscape-notary"
IDENTITY="Developer ID Application: Igor Afanasyev (6B85G693M7)"
ENTITLEMENTS="Deepscape/Deepscape.entitlements"

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
BUILD="$ROOT/build"
rm -rf "$BUILD"
mkdir -p "$BUILD"

echo "▸ Archiving (Release)…"
# arm64-only: the bundled GhosttyKit.xcframework has no x86_64 slice, and `archive`
# would otherwise try a universal build and fail to link x86_64.
xcodebuild -project Deepscape.xcodeproj -scheme Deepscape -configuration Release \
	-archivePath "$BUILD/Deepscape.xcarchive" ARCHS=arm64 ONLY_ACTIVE_ARCH=NO archive

# Re-sign the archived app with the Developer ID identity (hardened runtime + secure
# timestamp). This Xcode's `exportArchive` won't offer a developer-id path for this app,
# so we sign the archived product directly: inner Mach-O first, then the app bundle.
echo "▸ Signing with Developer ID (hardened runtime)…"
mkdir -p "$BUILD/export"
APP="$BUILD/export/Deepscape.app"
ditto "$BUILD/Deepscape.xcarchive/Products/Applications/Deepscape.app" "$APP"
codesign --force --options runtime --timestamp -s "$IDENTITY" "$APP/Contents/MacOS/ds"
codesign --force --options runtime --timestamp \
	--entitlements "$ROOT/$ENTITLEMENTS" -s "$IDENTITY" "$APP"
codesign --verify --strict --verbose=2 "$APP"

echo "▸ Submitting to Apple for notarization (waits for the result)…"
# Zip only for submission; ditto preserves the bundle's symlinks/permissions.
ditto -c -k --keepParent "$APP" "$BUILD/notarize.zip"
xcrun notarytool submit "$BUILD/notarize.zip" \
	--keychain-profile "$NOTARY_PROFILE" --wait

echo "▸ Stapling the ticket onto the app…"
xcrun stapler staple "$APP"

echo "▸ Packaging → ~/Downloads/Deepscape.zip"
ditto -c -k --sequesterRsrc --keepParent "$APP" "$HOME/Downloads/Deepscape.zip"

echo "▸ Verifying…"
spctl -a -vvv --type exec "$APP"
xcrun stapler validate "$APP"

echo "✅ Notarized & stapled → ~/Downloads/Deepscape.zip"
