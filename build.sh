#!/bin/zsh
# Builds a universal (Apple Silicon + Intel) AppVolume.app into ./build.
#
#   ./build.sh              build, ad-hoc signed
#   ./build.sh --install    build, copy to /Applications and launch
#
# Set SIGN_IDENTITY="Developer ID Application: Name (TEAMID)" to sign for distribution
# (enables the hardened runtime, required for notarization).
set -euo pipefail
cd "$(dirname "$0")"

# Assemble and sign outside the project: iCloud/File Provider folders re-add
# Finder metadata to bundles, which codesign rejects.
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
APP="$WORK/AppVolume.app"
BIN="$APP/Contents/MacOS/AppVolume"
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
    Sources/*.swift -o "$WORK/obj/AppVolume-$arch"
done
lipo -create "$WORK"/obj/AppVolume-arm64 "$WORK"/obj/AppVolume-x86_64 -output "$BIN"

if [[ "$SIGN_IDENTITY" == "-" ]]; then
  codesign --force --sign - "$APP"
else
  codesign --force --options runtime --timestamp --sign "$SIGN_IDENTITY" "$APP"
fi
codesign --verify --strict "$APP"
mkdir -p build
rm -rf build/AppVolume.app
ditto --noextattr --noqtn "$APP" build/AppVolume.app
echo "Built build/AppVolume.app ($(lipo -archs "$BIN"))"

if [[ "${1:-}" == "--install" ]]; then
  pkill -x AppVolume 2>/dev/null || true
  rm -rf /Applications/AppVolume.app
  ditto --noextattr --noqtn build/AppVolume.app /Applications/AppVolume.app
  open /Applications/AppVolume.app
  echo "Installed to /Applications and launched"
fi
