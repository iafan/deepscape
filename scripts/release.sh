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

# --- Self-update publishing (R2) ---------------------------------------------
# Uploads the notarized zip + a signed manifest so the in-app updater can find it, and the build's
# dSYMs beside the zip (Deepscape-<n>.dSYM.zip) so a report from another Mac can be symbolicated
# there. Requires:
#   - rclone configured with a remote (see `rclone config`); set R2_REMOTE to its name.
#   - the Ed25519 private key from `node scripts/gen-update-keys.mjs` at UPDATE_KEY.
R2_REMOTE="${R2_REMOTE:-deepscape-autoupdate}"     # rclone remote name
R2_BUCKET="${R2_BUCKET:-deepscape-autoupdate}"     # bucket
R2_CHANNEL="${R2_CHANNEL:-tip}"                    # channel folder (matches Updater.swift URL)
PUBLIC_BASE_URL="${PUBLIC_BASE_URL:-https://pub-3c12ebf9075f4c48986e5c8efbc87c09.r2.dev}"  # public host serving the bucket
UPDATE_KEY="${UPDATE_KEY:-$HOME/.deepscape-release/update-private-key.pem}"
KEEP="${KEEP:-3}"                                  # how many past zips to retain on R2

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
BUILD="$ROOT/build"
rm -rf "$BUILD"
mkdir -p "$BUILD"

# --- Build number ------------------------------------------------------------
# The build number lives in the `version` file, not the git commit count, so history can be
# squashed or rewritten without moving it backwards. Bump it now, before the archive, so the
# "Set Build Info" phase compiles this number into the app and the manifest advertises the same
# one. A failed run just skips a number, which is harmless (build numbers only need to increase).
VERSION_FILE="$ROOT/version"
BUILD_NUM=$(( $(tr -d '[:space:]' < "$VERSION_FILE") + 1 ))
echo "$BUILD_NUM" > "$VERSION_FILE"
echo "▸ Build number $BUILD_NUM"

echo "▸ Archiving (Release)…"
# arm64-only: the bundled GhosttyKit.xcframework has no x86_64 slice, and `archive`
# would otherwise try a universal build and fail to link x86_64.
xcodebuild -project Deepscape.xcodeproj -scheme Deepscape -configuration Release \
	-archivePath "$BUILD/Deepscape.xcarchive" ARCHS=arm64 ONLY_ACTIVE_ARCH=NO archive

# Keep this build's dSYMs: $BUILD is wiped on the next run, and a hang or crash report from the
# shipped app only symbolicates against the dSYM whose UUID matches its binary
# (scripts/symbolicate.mjs finds it here by UUID). Re-signing below doesn't change the UUID.
DSYM_STORE="${DSYM_STORE:-$HOME/.deepscape-release/dsyms}"
echo "▸ Saving dSYMs → $DSYM_STORE/$BUILD_NUM"
rm -rf "${DSYM_STORE:?}/$BUILD_NUM"
mkdir -p "$DSYM_STORE/$BUILD_NUM"
ditto "$BUILD/Deepscape.xcarchive/dSYMs" "$DSYM_STORE/$BUILD_NUM"
# The published copy keeps the <build> folder, so unzipping it into any folder gives that folder
# the store's layout and DSYM_STORE can point there.
DSYM_ZIP_NAME="Deepscape-$BUILD_NUM.dSYM.zip"
ditto -c -k --keepParent "$DSYM_STORE/$BUILD_NUM" "$BUILD/$DSYM_ZIP_NAME"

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

# --- Publish to R2 for the in-app updater ------------------------------------
if ! command -v rclone >/dev/null 2>&1; then
	echo "⚠️  rclone not found — skipping update publish. Install rclone and configure the '$R2_REMOTE' remote, then re-run." >&2
	exit 0
fi
if [ ! -f "$UPDATE_KEY" ]; then
	echo "⚠️  No signing key at $UPDATE_KEY — run 'node scripts/gen-update-keys.mjs' first. Skipping update publish." >&2
	exit 0
fi

ZIP_NAME="Deepscape-$BUILD_NUM.zip"
REMOTE_DIR="$R2_REMOTE:$R2_BUCKET/$R2_CHANNEL"

echo "▸ Signing update manifest (build $BUILD_NUM)…"
cp "$HOME/Downloads/Deepscape.zip" "$BUILD/$ZIP_NAME"
node "$ROOT/scripts/sign-update.mjs" \
	--zip "$BUILD/$ZIP_NAME" \
	--out "$BUILD/manifest.json" \
	--jsonp "$BUILD/manifest.js" \
	--url "$PUBLIC_BASE_URL/$R2_CHANNEL/$ZIP_NAME" \
	--app "$APP" \
	--buildinfo "$ROOT/Deepscape/BuildInfo.swift" \
	--key "$UPDATE_KEY"

echo "▸ Uploading to R2 ($REMOTE_DIR)…"
# --s3-no-check-bucket: scoped R2 tokens can't CreateBucket; skip rclone's bucket probe/create.
# Upload the zip FIRST, then flip the manifests last — the manifest is what triggers clients.
# manifest.js is the JSONP twin the website loads cross-origin; both serve no-cache so version
# flips propagate (the versioned zips are immutable and can cache forever).
rclone copyto --s3-no-check-bucket "$BUILD/$ZIP_NAME" "$REMOTE_DIR/$ZIP_NAME"
rclone copyto --s3-no-check-bucket "$BUILD/$DSYM_ZIP_NAME" "$REMOTE_DIR/$DSYM_ZIP_NAME"
rclone copyto --s3-no-check-bucket "$BUILD/manifest.js" "$REMOTE_DIR/manifest.js" \
	--header-upload "Cache-Control: no-cache"
rclone copyto --s3-no-check-bucket "$BUILD/manifest.json" "$REMOTE_DIR/manifest.json" \
	--header-upload "Cache-Control: no-cache"

echo "▸ Pruning old builds on R2 (keeping newest $KEEP)…"
# List Deepscape-<n>.zip, sort by the numeric build, delete all but the newest N, each with its
# Deepscape-<n>.dSYM.zip (absent for a build released before dSYMs were published, hence the
# ignored failure).
# (read loop, not mapfile — macOS ships bash 3.2, which has no mapfile.)
BUILDS=()
while IFS= read -r n; do
	BUILDS+=("$n")
done < <(rclone lsf "$REMOTE_DIR/" --include "Deepscape-*.zip" 2>/dev/null \
	| sed -E 's/^Deepscape-([0-9]+)\.zip$/\1/' | grep -E '^[0-9]+$' | sort -n)
total=${#BUILDS[@]}
if (( total > KEEP )); then
	for (( i = 0; i < total - KEEP; i++ )); do
		echo "  deleting Deepscape-${BUILDS[$i]}.zip"
		rclone deletefile "$REMOTE_DIR/Deepscape-${BUILDS[$i]}.zip"
		rclone deletefile "$REMOTE_DIR/Deepscape-${BUILDS[$i]}.dSYM.zip" 2>/dev/null || true
	done
fi

echo "✅ Published build $BUILD_NUM → $PUBLIC_BASE_URL/$R2_CHANNEL/manifest.json"

# Record the published build number only once the release is live, so a failed run never commits
# a number that wasn't shipped. The path-limited commit takes only `version`, leaving any other
# staged or unstaged work untouched.
echo "▸ Committing build number ${BUILD_NUM}…"
git -C "$ROOT" commit -q -m "release: bump build to $BUILD_NUM" -- "$VERSION_FILE"
