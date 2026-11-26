#!/bin/zsh
# Packages "build/App Volume.app" into build/app-volume-<version>.dmg with an
# Applications shortcut, so users can drag-and-drop install.
#
# Optional notarization (needs a paid Apple Developer account):
#   xcrun notarytool store-credentials appvolume --apple-id … --team-id … --password <app-specific>
#   NOTARY_PROFILE=appvolume SIGN_IDENTITY="Developer ID Application: …" ./scripts/make-dmg.sh
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Info.plist)
DMG="build/app-volume-$VERSION.dmg"
STAGE=$(mktemp -d)/dmg
trap 'rm -rf "${STAGE:h}"' EXIT

rm -f "$DMG"
mkdir -p "$STAGE"
EXPORT_TO="$STAGE" zsh build.sh
codesign --verify --strict "$STAGE/App Volume.app"
ln -s /Applications "$STAGE/Applications"

hdiutil create -volname "App Volume $VERSION" -srcfolder "$STAGE" -fs HFS+ -format UDZO -ov "$DMG" >/dev/null
if [[ -n "${SIGN_IDENTITY:-}" && "$SIGN_IDENTITY" != "-" ]]; then
  codesign --force --timestamp --sign "$SIGN_IDENTITY" "$DMG"
fi
if [[ -n "${NOTARY_PROFILE:-}" ]]; then
  xcrun notarytool submit "$DMG" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$DMG"
fi

shasum -a 256 "$DMG"
echo "Created $DMG"
