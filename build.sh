#!/bin/zsh
# Builds a universal (Apple Silicon + Intel) App Volume.app into ./build.
#
#   ./build.sh              build, ad-hoc signed
#   ./build.sh --install    build, copy to /Applications and launch
#
# Set SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" to sign for distribution
# (enables the hardened runtime, required for notarization).
set -euo pipefail
cd "$(dirname "$0")"

NAME="App Volume"   # bundle name shown in Finder
EXEC=app-volume     # executable inside the bundle

# Assemble and sign outside the project: iCloud/File Provider folders re-add
# Finder metadata to bundles, which codesign rejects.
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
APP="$WORK/$NAME.app"
BIN="$APP/Contents/MacOS/$EXEC"
SIGN_IDENTITY="${SIGN_IDENTITY:--}"
MIN_MACOS=14.4

mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$WORK/obj"
cp Info.plist "$APP/Contents/Info.plist"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

for arch in arm64 x86_64; do
  echo "Compiling $arch…"
  swiftc -O -swift-version 5 -parse-as-library \
    -target "$arch-apple-macos$MIN_MACOS" \
    -framework SwiftUI -framework AppKit -framework CoreAudio -framework AudioToolbox \
    Sources/*.swift -o "$WORK/obj/$EXEC-$arch"
done
lipo -create "$WORK/obj/$EXEC-arm64" "$WORK/obj/$EXEC-x86_64" -output "$BIN"

if [[ "$SIGN_IDENTITY" == "-" ]]; then
  codesign --force --sign - "$APP"
else
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
fi
codesign --verify --strict "$APP"
# make-dmg.sh passes EXPORT_TO to get a pristine signed copy (outside iCloud).
if [[ -n "${EXPORT_TO:-}" ]]; then
  ditto "$APP" "$EXPORT_TO/$NAME.app"
fi
mkdir -p build
rm -rf "build/$NAME.app"
ditto --noextattr --noqtn "$APP" "build/$NAME.app"
echo "Built build/$NAME.app ($(lipo -archs "$BIN"))"

if [[ "${1:-}" == "--install" ]]; then
  pkill -x "$EXEC" 2>/dev/null || true
  rm -rf "/Applications/$NAME.app"
  ditto --noextattr --noqtn "build/$NAME.app" "/Applications/$NAME.app"
  open "/Applications/$NAME.app"
  echo "Installed to /Applications and launched"
fi
