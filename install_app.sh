#!/bin/zsh
set -euo pipefail

ROOT="/Users/mike/Developer/test-projects/VibeController"
APP_NAME="VibeController.app"
SOURCE_APP="$ROOT/$APP_NAME"
TARGET_DIR="$HOME/Applications"
TARGET_APP="$TARGET_DIR/$APP_NAME"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
SIGNING_IDENTITY="${SIGNING_IDENTITY:-Apple Development: Michal Pyrka (B6H3TK7577)}"

"$ROOT/build_app.sh" >/dev/null

mkdir -p "$TARGET_DIR"
rm -rf "$TARGET_APP"
cp -R "$SOURCE_APP" "$TARGET_APP"

# Strip transient attributes from the copied bundle, then ad-hoc sign the final install.
xattr -cr "$TARGET_APP"
codesign --remove-signature "$TARGET_APP/Contents/MacOS/VibeController" 2>/dev/null || true
codesign --force --deep --sign "$SIGNING_IDENTITY" "$TARGET_APP"

"$LSREGISTER" -f "$TARGET_APP" >/dev/null 2>&1 || true
open "$TARGET_APP"

echo "$TARGET_APP"
