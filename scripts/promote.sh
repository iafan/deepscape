#!/bin/bash
#
# Promote the current tip build to the beta channel on R2.
#
# Republishes the build that tip's manifest currently advertises under the beta folder: it
# server-side copies the versioned zip (and its dSYMs zip) tip → beta, rewrites the manifest's
# zipURL to the beta path, regenerates the JSONP twin, and uploads both (manifest last). Nothing is
# rebuilt or re-signed — the Ed25519 signature covers the raw zip bytes, so it stays valid when the
# same zip is served from another folder (see scripts/promote-update.mjs). No signing key is needed.
#
# Usage: scripts/promote.sh
#
set -euo pipefail

# Mirrors the R2 config in scripts/release.sh; override via env vars the same way.
R2_REMOTE="${R2_REMOTE:-deepscape-autoupdate}"     # rclone remote name
R2_BUCKET="${R2_BUCKET:-deepscape-autoupdate}"     # bucket
FROM_CHANNEL="${FROM_CHANNEL:-tip}"                # channel to promote from
TO_CHANNEL="${TO_CHANNEL:-beta}"                   # channel to promote into
PUBLIC_BASE_URL="${PUBLIC_BASE_URL:-https://pub-3c12ebf9075f4c48986e5c8efbc87c09.r2.dev}"
KEEP="${KEEP:-3}"                                  # how many past zips to retain in the beta folder

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
BUILD="$ROOT/build-promote"   # separate from release.sh's build/ so a promote never clobbers a build
rm -rf "$BUILD"
mkdir -p "$BUILD"

if ! command -v rclone >/dev/null 2>&1; then
	echo "⚠️  rclone not found — install it and configure the '$R2_REMOTE' remote (see 'rclone config')." >&2
	exit 1
fi

FROM_DIR="$R2_REMOTE:$R2_BUCKET/$FROM_CHANNEL"
TO_DIR="$R2_REMOTE:$R2_BUCKET/$TO_CHANNEL"

echo "▸ Reading $FROM_CHANNEL manifest…"
rclone cat "$FROM_DIR/manifest.json" > "$BUILD/source-manifest.json"
BUILD_NUM=$(node -e 'process.stdout.write(String(JSON.parse(require("fs").readFileSync(0,"utf8")).build))' < "$BUILD/source-manifest.json")
if ! [[ "$BUILD_NUM" =~ ^[0-9]+$ ]]; then
	echo "❌ Could not read a build number from $FROM_CHANNEL/manifest.json" >&2
	exit 1
fi
ZIP_NAME="Deepscape-$BUILD_NUM.zip"
DSYM_ZIP_NAME="Deepscape-$BUILD_NUM.dSYM.zip"
echo "▸ Promoting build $BUILD_NUM ($FROM_CHANNEL → $TO_CHANNEL)"

# Confirm the source zip is still present (tip prunes to the newest KEEP, so an old manifest could
# outlive its zip).
if ! rclone lsf "$FROM_DIR/$ZIP_NAME" >/dev/null 2>&1; then
	echo "❌ $FROM_CHANNEL/$ZIP_NAME is gone from R2 (pruned?) — nothing to promote." >&2
	exit 1
fi

echo "▸ Retargeting manifest at $TO_CHANNEL/${ZIP_NAME}…"
node "$ROOT/scripts/promote-update.mjs" \
	--in "$BUILD/source-manifest.json" \
	--out "$BUILD/manifest.json" \
	--jsonp "$BUILD/manifest.js" \
	--url "$PUBLIC_BASE_URL/$TO_CHANNEL/$ZIP_NAME"

echo "▸ Copying zip $FROM_CHANNEL → $TO_CHANNEL (server-side)…"
# Same remote/bucket: rclone copies within R2 without downloading. Zip FIRST, then flip the
# manifests last — the manifest is what triggers clients. no-cache on the manifests so the flip
# propagates; the versioned zip is immutable and caches forever.
rclone copyto --s3-no-check-bucket "$FROM_DIR/$ZIP_NAME" "$TO_DIR/$ZIP_NAME"
# The dSYMs travel with the build, so they outlive its pruning from tip. A build released before
# dSYMs were published has none.
if rclone lsf "$FROM_DIR/$DSYM_ZIP_NAME" 2>/dev/null | grep -q .; then
	rclone copyto --s3-no-check-bucket "$FROM_DIR/$DSYM_ZIP_NAME" "$TO_DIR/$DSYM_ZIP_NAME"
fi
rclone copyto --s3-no-check-bucket "$BUILD/manifest.js" "$TO_DIR/manifest.js" \
	--header-upload "Cache-Control: no-cache"
rclone copyto --s3-no-check-bucket "$BUILD/manifest.json" "$TO_DIR/manifest.json" \
	--header-upload "Cache-Control: no-cache"

echo "▸ Pruning old builds in $TO_CHANNEL (keeping newest $KEEP)…"
# List Deepscape-<n>.zip, sort by the numeric build, delete all but the newest N, each with its
# Deepscape-<n>.dSYM.zip (absent for a build released before dSYMs were published, hence the
# ignored failure).
# (read loop, not mapfile — macOS ships bash 3.2, which has no mapfile.)
BUILDS=()
while IFS= read -r n; do
	BUILDS+=("$n")
done < <(rclone lsf "$TO_DIR/" --include "Deepscape-*.zip" 2>/dev/null \
	| sed -E 's/^Deepscape-([0-9]+)\.zip$/\1/' | grep -E '^[0-9]+$' | sort -n)
total=${#BUILDS[@]}
if (( total > KEEP )); then
	for (( i = 0; i < total - KEEP; i++ )); do
		echo "  deleting Deepscape-${BUILDS[$i]}.zip"
		rclone deletefile "$TO_DIR/Deepscape-${BUILDS[$i]}.zip"
		rclone deletefile "$TO_DIR/Deepscape-${BUILDS[$i]}.dSYM.zip" 2>/dev/null || true
	done
fi

echo "✅ Promoted build $BUILD_NUM → $PUBLIC_BASE_URL/$TO_CHANNEL/manifest.json"
