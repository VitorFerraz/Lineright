#!/bin/bash
# Puts App/build/Lineright.app into App/build/Lineright-<version>.dmg, beside a shortcut to Applications.
# Run scripts/build-app.sh first.
#
# With an app signed by a Developer ID, set LINERIGHT_NOTARY_PROFILE to a profile saved with
# `xcrun notarytool store-credentials` and Apple checks the image, so macOS opens it without a warning.
set -euo pipefail
cd "$(dirname "$0")/.."

APP=build/Lineright.app
VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP/Contents/Info.plist")"
[ "$VERSION" = "$(cat VERSION)" ] || { echo "The app is $VERSION but VERSION says $(cat VERSION). Rebuild it." >&2; exit 1; }
[ -x "$APP/Contents/MacOS/WritingModel" ] || { echo "The app has no writing helper. Build it on Apple silicon." >&2; exit 1; }
codesign --verify --strict --deep "$APP"

DMG="build/Lineright-$VERSION.dmg"
STAGE="$(mktemp -d build/dmg.XXXXXXXX)"
trap 'rm -rf "$STAGE"' EXIT
ditto "$APP" "$STAGE/Lineright.app"
ln -s /Applications "$STAGE/Applications"
python3 scripts/dmg-layout.py "$STAGE/.DS_Store"
hdiutil create -quiet -ov -fs HFS+ -volname Lineright -srcfolder "$STAGE" -format ULMO "$DMG"

if [ -n "${LINERIGHT_NOTARY_PROFILE:-}" ]; then
    xcrun notarytool submit "$DMG" --keychain-profile "$LINERIGHT_NOTARY_PROFILE" --wait
    xcrun stapler staple "$DMG"
fi
hdiutil verify -quiet "$DMG"
echo "bytes:  $(stat -f %z "$DMG")"
echo "sha256: $(shasum -a 256 "$DMG" | cut -d' ' -f1)"
echo "file:   $PWD/$DMG"
