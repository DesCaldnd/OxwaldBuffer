#!/usr/bin/env bash
# make_dmg.sh [output_dir] [prebuilt_app]
set -euo pipefail

APP_DIR="$(cd "$(dirname "$0")/.." && pwd)"
OUT_DIR="${1:-$APP_DIR/../../dist/macos}"
VERSION="$(sed -n 's/^version: *\([^+]*\).*/\1/p' "$APP_DIR/pubspec.yaml")"
if [[ $# -lt 2 ]]; then
  (cd "$APP_DIR" && flutter build macos --release)
fi
APP="${2:-$APP_DIR/build/macos/Build/Products/Release/OxwaldBuffer.app}"
mkdir -p "$OUT_DIR"
DMG="$OUT_DIR/OxwaldBuffer-$VERSION-macos.dmg"
WORK="$(mktemp -d)"
cleanup() {
  if [[ -d "$WORK/mount/OxwaldBuffer.app" ]]; then
    hdiutil detach "$WORK/mount" >/dev/null || return
  fi
  rm -rf "$WORK"
}
trap cleanup EXIT

mkdir "$WORK/stage"
ditto "$APP" "$WORK/stage/OxwaldBuffer.app"
ln -s /Applications "$WORK/stage/Applications"
hdiutil create -volname OxwaldBuffer -srcfolder "$WORK/stage" -fs HFS+ \
  -format UDZO -imagekey zlib-level=9 -ov "$WORK/install.dmg" >/dev/null
hdiutil verify "$WORK/install.dmg" >/dev/null
hdiutil attach -readonly -nobrowse -mountpoint "$WORK/mount" "$WORK/install.dmg" >/dev/null
test "$(readlink "$WORK/mount/Applications")" = /Applications
ditto "$WORK/mount/OxwaldBuffer.app" "$WORK/OxwaldBuffer.app"
hdiutil detach "$WORK/mount" >/dev/null
installed="$WORK/OxwaldBuffer.app"
test -x "$installed/Contents/MacOS/OxwaldBuffer"
lipo "$installed/Contents/MacOS/OxwaldBuffer" -verify_arch arm64
test "$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$installed/Contents/Info.plist")" = ru.oxwald.buffer
codesign --verify --deep --strict --all-architectures "$installed"
mv -f "$WORK/install.dmg" "$DMG"
echo "$DMG"
