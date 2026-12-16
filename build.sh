#!/bin/bash
# Builds Bear Shot.app.
#   ./build.sh             build, install to /Applications (or ~/Applications) and launch
#   ./build.sh --no-run    build and install only
#   ./build.sh --package   build a universal (Apple silicon + Intel) app and zip it for sharing;
#                          nothing is installed
set -euo pipefail
cd "$(dirname "$0")"

APP="Bear Shot"        # app bundle and display name
EXE="BearShot"         # executable / SwiftPM product
MODE="${1:-}"
# Build products stay out of the source folder.
BUILD_DIR="$HOME/Library/Caches/BearShot-build"
STAGE="$BUILD_DIR/stage/$APP.app"

if [ "$MODE" = "--package" ]; then
  ARCHS=(arm64 x86_64)
else
  ARCHS=(arm64)
fi

BINARIES=()
for ARCH in "${ARCHS[@]}"; do
  echo "▸ Compiling for $ARCH…"
  swift build -c release --arch "$ARCH" --scratch-path "$BUILD_DIR"
  # Each architecture builds into the same folder, so keep a copy before the next one.
  mkdir -p "$BUILD_DIR/bin-$ARCH"
  cp "$(swift build -c release --arch "$ARCH" --scratch-path "$BUILD_DIR" --show-bin-path)/$EXE" "$BUILD_DIR/bin-$ARCH/$EXE"
  BINARIES+=("$BUILD_DIR/bin-$ARCH/$EXE")
done

if [ ! -f Resources/AppIcon.icns ]; then
  echo "▸ Making icon…"
  ICONSET="$BUILD_DIR/AppIcon.iconset"
  rm -rf "$ICONSET"
  swift Scripts/make-icon.swift "$ICONSET"
  iconutil -c icns "$ICONSET" -o Resources/AppIcon.icns
fi

echo "▸ Bundling…"
rm -rf "$STAGE"
mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources"
if [ "${#BINARIES[@]}" -gt 1 ]; then
  lipo -create "${BINARIES[@]}" -output "$STAGE/Contents/MacOS/$EXE"
else
  cp "${BINARIES[0]}" "$STAGE/Contents/MacOS/$EXE"
fi
cp Resources/Info.plist "$STAGE/Contents/Info.plist"
cp Resources/AppIcon.icns "$STAGE/Contents/Resources/AppIcon.icns"

# Sign with the local certificate (Scripts/make-signing-cert.sh) so macOS keeps the
# Screen Recording permission across updates; fall back to ad-hoc if it's missing.
SIGN_ID="$(security find-certificate -c "SnapMark Local Signing" -Z "$HOME/Library/Keychains/login.keychain-db" 2>/dev/null | awk '/SHA-1 hash/ {print $3; exit}')"
if [ -n "$SIGN_ID" ]; then
  echo "▸ Signing with 'SnapMark Local Signing'…"
  codesign --force --sign "$SIGN_ID" --identifier app.snapmark.SnapMark "$STAGE"
else
  echo "▸ Signing ad-hoc (run Scripts/make-signing-cert.sh to keep permissions across rebuilds)…"
  codesign --force --sign - --identifier app.snapmark.SnapMark "$STAGE"
fi

if [ "$MODE" = "--package" ]; then
  VERSION="$(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' Resources/Info.plist)"
  DIST="$BUILD_DIR/dist"
  ZIP="$DIST/BearShot-$VERSION.zip"
  mkdir -p "$DIST"
  rm -f "$ZIP"
  ditto -c -k --sequesterRsrc --keepParent "$STAGE" "$ZIP"
  echo "✓ Packaged ($(lipo -archs "$STAGE/Contents/MacOS/$EXE")): $ZIP"
  exit 0
fi

DEST_DIR="/Applications"
[ -w "$DEST_DIR" ] || DEST_DIR="$HOME/Applications"
DEST="$DEST_DIR/$APP.app"

echo "▸ Installing to $DEST…"
# Quit the running copy (also the old "SnapMark" build, which the new app moves to the Trash).
for PROC in "$EXE" SnapMark; do
  if pgrep -x "$PROC" >/dev/null; then
    pkill -x "$PROC" || true
    for _ in $(seq 1 25); do pgrep -x "$PROC" >/dev/null || break; sleep 0.2; done
  fi
done
rm -rf "$DEST"
cp -R "$STAGE" "$DEST"

if [ "$MODE" != "--no-run" ]; then
  open "$DEST"
fi
echo "✓ Done: $DEST"
