#!/bin/zsh
set -euo pipefail

ROOT="${0:A:h}"
APP_NAME="VibeController.app"
SOURCE_APP="$ROOT/$APP_NAME"
TARGET_DIR="$HOME/Applications"
TARGET_APP="$TARGET_DIR/$APP_NAME"
LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"

"$ROOT/build_app.sh" >/dev/null

mkdir -p "$TARGET_DIR"
rm -rf "$TARGET_APP"
cp -R "$SOURCE_APP" "$TARGET_APP"

codesign --verify --strict "$TARGET_APP"

"$LSREGISTER" -f "$TARGET_APP" >/dev/null 2>&1 || true
if [[ "${1:-}" == "--launch" ]]; then open "$TARGET_APP"; fi

echo "$TARGET_APP"
