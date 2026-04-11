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
# Using a stable Apple Development identity lets macOS remember TCC
# (Accessibility + Bluetooth) grants across rebuilds — ad-hoc signing changes
# the code hash every build and the system re-prompts.
#
# Override the identity by exporting VIBE_SIGN_IDENTITY before running. Set it
# to "-" for ad-hoc signing (fine for local testing, but expect re-prompts).
SIGN_IDENTITY="${VIBE_SIGN_IDENTITY:-Apple Development: Michal Pyrka (B6H3TK7577)}"
ENTITLEMENTS="$ROOT/App/VibeController.entitlements"

codesign --remove-signature "$MACOS_DIR/VibeController" 2>/dev/null || true
codesign --force --deep --options runtime \
    --entitlements "$ENTITLEMENTS" \
    --sign "$SIGN_IDENTITY" "$APP_DIR"

echo "$APP_DIR"
