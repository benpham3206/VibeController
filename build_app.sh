#!/bin/zsh
set -euo pipefail

ROOT="/Users/mike/Developer/test-projects/VibeController"
BUILD_DIR="$ROOT/.build/debug"
APP_NAME="VibeController.app"
APP_DIR="$ROOT/$APP_NAME"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"

cd "$ROOT"
swift build

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR"

cp "$ROOT/App/Info.plist" "$CONTENTS_DIR/Info.plist"
cp "$BUILD_DIR/VibeController" "$MACOS_DIR/VibeController"
chmod +x "$MACOS_DIR/VibeController"

# SwiftPM's built executable may already carry a signature state that becomes
# invalid once copied into a new bundle layout. Clear it and sign the bundle.
codesign --remove-signature "$MACOS_DIR/VibeController" 2>/dev/null || true
codesign --force --deep --sign - "$APP_DIR"

echo "$APP_DIR"
