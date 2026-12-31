#!/bin/bash
# Builds Lineright in release mode and assembles App/build/Lineright.app.
# Signs with LINERIGHT_SIGNING_IDENTITY, else the first "Apple Development" identity, else the
# "Lineright Local Signing" certificate, else ad-hoc.
set -euo pipefail

APP_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$APP_DIR"

build_release() {
    if [[ -n "${LINERIGHT_SCRATCH_PATH:-}" ]]; then
        swift build --scratch-path "$LINERIGHT_SCRATCH_PATH" -c release "$@"
    else
        swift build -c release "$@"
    fi
}
build_release --product Lineright
BIN="$(build_release --show-bin-path)/Lineright"

if [[ "$(uname -m)" == arm64 ]]; then
    # SwiftPM alone doesn't compile MLX's Metal kernels. Keep the helper's graph pinned.
    # The prefix map keeps this folder's path out of the binary.
    (cd LocalModel && xcodebuild -quiet -scheme WritingModel -configuration Release \
        -destination 'platform=macOS,arch=arm64' -derivedDataPath "$PWD/build" \
        -onlyUsePackageVersionsFromResolvedFile -skipPackagePluginValidation \
        "OTHER_CFLAGS=\$(inherited) -ffile-prefix-map=$PWD=." "OTHER_CPLUSPLUSFLAGS=\$(inherited) -ffile-prefix-map=$PWD=." \
        "OTHER_SWIFT_FLAGS=\$(inherited) -file-prefix-map $PWD=." build)
    MODEL_PRODUCTS="$APP_DIR/LocalModel/build/Build/Products/Release"
fi

BUNDLE="build/Lineright.app"
if [[ "${LINERIGHT_FRESH_BUILD:-0}" == 1 ]]; then
    mkdir -p build
    BUNDLE="$(mktemp -d build/release.XXXXXXXX)/Lineright.app"
fi
# Remove only the previous bundle (relative to App/).
if [ -d "$APP_DIR/build/Lineright.app" ]; then rm -r "$APP_DIR/build/Lineright.app"; fi
mkdir -p "$BUNDLE/Contents/MacOS" "$BUNDLE/Contents/Resources"
cp "$BIN" "$BUNDLE/Contents/MacOS/Lineright"
# The debug map holds this folder's path. Function names stay for crash reports.
strip -S "$BUNDLE/Contents/MacOS/Lineright"
if [[ -n "${MODEL_PRODUCTS:-}" ]]; then
    cp "$MODEL_PRODUCTS/WritingModel" "$BUNDLE/Contents/MacOS/"
    cp -R "$MODEL_PRODUCTS/mlx-swift_Cmlx.bundle" "$MODEL_PRODUCTS/swift-transformers_Hub.bundle" \
        "$MODEL_PRODUCTS/swift-crypto_Crypto.bundle" "$BUNDLE/Contents/Resources/"
fi

cp "$APP_DIR/../LICENSE" "$APP_DIR/../THIRD-PARTY-NOTICES.md" "$BUNDLE/Contents/Resources/"

cat > "$BUNDLE/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key><string>io.github.vitorferraz.lineright</string>
    <key>CFBundleName</key><string>Lineright</string>
    <key>CFBundleDisplayName</key><string>Lineright</string>
    <key>CFBundleExecutable</key><string>Lineright</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>0</string>
    <key>CFBundleVersion</key><string>0</string>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleLocalizations</key><array><string>en</string><string>pt-BR</string></array>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSAccessibilityUsageDescription</key><string>Lineright reads the text field you are typing in to underline spelling and grammar mistakes, and edits it when you pick a fix.</string>
</dict>
</plist>
PLIST

VERSION="$(cat VERSION)"
/usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" -c "Set :CFBundleVersion $VERSION" "$BUNDLE/Contents/Info.plist"

# Optional app icon: Assets/AppIcon.icns (made with scripts/make-icns.sh).
if [ -f "$APP_DIR/Assets/AppIcon.icns" ]; then
    cp "$APP_DIR/Assets/AppIcon.icns" "$BUNDLE/Contents/Resources/AppIcon.icns"
    /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$BUNDLE/Contents/Info.plist"
fi

# "Lineright Local Signing" is a self-signed certificate in the login keychain (scripts/make-signing-cert.sh).
# Untrusted is fine: codesign only needs the key, and the Accessibility grant is tied to the certificate,
# so it survives rebuilds.
find_identity() { security find-identity -p codesigning | grep "\"$1" | head -1 | awk '{print $2}' || true; }
if [ -n "${LINERIGHT_SIGNING_IDENTITY:-}" ]; then
    IDENTITY="$(find_identity "$LINERIGHT_SIGNING_IDENTITY")"
    [ -n "$IDENTITY" ] || { echo "No signing identity named $LINERIGHT_SIGNING_IDENTITY" >&2; exit 1; }
else
    IDENTITY="$(find_identity 'Apple Development')"
    [ -n "$IDENTITY" ] || IDENTITY="$(find_identity 'Lineright Local Signing')"
fi
# A Developer ID can be notarized, which needs the hardened runtime and a timestamp.
OPTIONS=()
if security find-identity -p codesigning | grep "$IDENTITY" | grep -q "Developer ID Application" && [ -n "$IDENTITY" ]; then
    OPTIONS=(--options runtime --timestamp)
fi
if [[ -f "$BUNDLE/Contents/MacOS/WritingModel" ]]; then
    codesign --force ${OPTIONS[@]+"${OPTIONS[@]}"} --sign "${IDENTITY:--}" "$BUNDLE/Contents/MacOS/WritingModel"
fi
codesign --force ${OPTIONS[@]+"${OPTIONS[@]}"} --sign "${IDENTITY:--}" --identifier io.github.vitorferraz.lineright "$BUNDLE"
if [ -z "$IDENTITY" ]; then
    echo "WARNING: no signing identity found, signed ad-hoc."
    echo "WARNING: macOS ties the Accessibility grant to this exact build. After every rebuild, re-enable"
    echo "         Lineright in System Settings > Privacy & Security > Accessibility"
    echo "         (remove it with '-' and add it again if the toggle has no effect)."
fi
codesign --verify --verbose=1 "$BUNDLE"
echo "Built $APP_DIR/$BUNDLE"
