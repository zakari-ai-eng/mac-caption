#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT_DIR/.build/arm64-apple-macosx/debug"
APP_DIR="$ROOT_DIR/dist/MacCaption.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"

mkdir -p "$ROOT_DIR/.cache/clang" "$ROOT_DIR/dist"

SWIFT_MODULECACHE_PATH="$ROOT_DIR/.cache/clang" \
CLANG_MODULE_CACHE_PATH="$ROOT_DIR/.cache/clang" \
swift build --package-path "$ROOT_DIR"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR"

cp "$BUILD_DIR/LiveCaptionTransparent" "$MACOS_DIR/MacCaption"
cp "$ROOT_DIR/Resources/Info.plist" "$CONTENTS_DIR/Info.plist"

chmod +x "$MACOS_DIR/MacCaption"

echo "Built app bundle at: $APP_DIR"
