#!/usr/bin/env bash
# Builds the macOS release and packs it into a drag-to-Applications DMG:
#   client/app/tool/make_dmg.sh [output_dir]
# Output: <output_dir>/RemoteBuffer-<version>-macos.dmg (default: repo dist/macos).
set -euo pipefail

APP_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="${1:-$APP_DIR/../../dist/macos}"
VERSION="$(sed -n 's/^version: *\([^+]*\).*/\1/p' "$APP_DIR/pubspec.yaml")"

cd "$APP_DIR"
flutter build macos --release

APP="$APP_DIR/build/macos/Build/Products/Release/Remote Buffer.app"
STAGE="$(mktemp -d)"
trap 'rm -rf "$STAGE"' EXIT

cp -R "$APP" "$STAGE/"
ln -s /Applications "$STAGE/Applications"

mkdir -p "$OUT_DIR"
DMG="$OUT_DIR/RemoteBuffer-$VERSION-macos.dmg"
rm -f "$DMG"
hdiutil create -volname "Remote Buffer $VERSION" -srcfolder "$STAGE" -fs HFS+ \
  -format UDZO -imagekey zlib-level=9 -ov "$DMG" >/dev/null
echo "$DMG"
