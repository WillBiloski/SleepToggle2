#!/bin/bash
#
# build.sh — compile SleepToggle.app from source. Idempotent.

set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
cd "$SCRIPT_DIR"

APP_BUNDLE="build/SleepToggle.app"
CONTENTS="$APP_BUNDLE/Contents"

echo "Cleaning previous build..."
rm -rf "$APP_BUNDLE"

mkdir -p "$CONTENTS/MacOS"
mkdir -p "$CONTENTS/Resources"

echo "Compiling Sources/*.swift..."
swiftc -O -swift-version 5 -framework Carbon -o "$CONTENTS/MacOS/SleepToggle" Sources/*.swift

echo "Copying Info.plist..."
cp Info.plist "$CONTENTS/Info.plist"

echo "Copying sleep-toggle.sh..."
cp Resources/sleep-toggle.sh "$CONTENTS/Resources/sleep-toggle.sh"
chmod +x "$CONTENTS/Resources/sleep-toggle.sh"

echo "Generating AppIcon.icns..."
ICON_WORKDIR="$(mktemp -d /tmp/sleeptoggle-icon.XXXXXX)"
trap 'rm -rf "$ICON_WORKDIR"' EXIT
swift Resources/make-icon.swift "$ICON_WORKDIR"
iconutil -c icns "$ICON_WORKDIR/AppIcon.iconset" -o "$CONTENTS/Resources/AppIcon.icns"

# Ad-hoc signature over the whole bundle: without it macOS doesn't tie the app
# to its Info.plist, and refuses to let it show notifications.
echo "Signing..."
codesign --force --sign - "$APP_BUNDLE"

echo
echo "Build succeeded: $SCRIPT_DIR/$APP_BUNDLE"
