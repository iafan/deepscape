#!/bin/sh

PLIST_NAME="com.ttyd.plist"
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
SOURCE="$SCRIPT_DIR/$PLIST_NAME"
TARGET="$HOME/Library/LaunchAgents/$PLIST_NAME"

if [ -e "$TARGET" ]; then
    echo "Removing existing symlink/file at $TARGET"
    rm "$TARGET"
fi

ln -s "$SOURCE" "$TARGET"
echo "Symlink created: $TARGET -> $SOURCE"

launchctl bootstrap "gui/$(id -u)" "$TARGET"
echo "Agent loaded."
