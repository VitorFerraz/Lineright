#!/bin/bash
# Builds Lineright in release mode and assembles App/build/Lineright.app.
# Signs with the first "Apple Development" identity if there is one, otherwise ad-hoc.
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
    (cd LocalModel && xcodebuild -quiet -scheme WritingModel -configuration Release \
        -destination 'platform=macOS,arch=arm64' -derivedDataPath "$PWD/build" \
        -onlyUsePackageVersionsFromResolvedFile -skipPackagePluginValidation build)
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
if [[ -n "${MODEL_PRODUCTS:-}" ]]; then
    cp "$MODEL_PRODUCTS/WritingModel" "$BUNDLE/Contents/MacOS/"
    cp -R "$MODEL_PRODUCTS/mlx-swift_Cmlx.bundle" "$MODEL_PRODUCTS/swift-transformers_Hub.bundle" \
        "$MODEL_PRODUCTS/swift-crypto_Crypto.bundle" "$BUNDLE/Contents/Resources/"
fi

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
    <key>CFBundleShortVersionString</key><string>1.0</string>
    <key>CFBundleVersion</key><string>1</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSUIElement</key><true/>
    <key>NSAccessibilityUsageDescription</key><string>Lineright reads the text field you are typing in to underline spelling and grammar mistakes, and edits it when you pick a fix.</string>
</dict>
</plist>
PLIST

# Optional app icon: Assets/AppIcon.icns (made with scripts/make-icns.sh).
if [ -f "$APP_DIR/Assets/AppIcon.icns" ]; then
    cp "$APP_DIR/Assets/AppIcon.icns" "$BUNDLE/Contents/Resources/AppIcon.icns"
    /usr/libexec/PlistBuddy -c "Add :CFBundleIconFile string AppIcon" "$BUNDLE/Contents/Info.plist"
fi

IDENTITY="$(security find-identity -v -p codesigning | grep '"Apple Development' | head -1 | sed -E 's/.*"(.*)".*/\1/' || true)"
# Fallback: a self-signed "Lineright Local Signing" certificate in the login keychain (made with
# scripts/make-signing-cert.sh). Untrusted is fine: codesign only needs the key, and the Accessibility
# grant is tied to the certificate, so it survives rebuilds.
LOCAL_HASH="$(security find-identity -p codesigning | grep '"Lineright Local Signing"' | head -1 | awk '{print $2}' || true)"
if [[ -f "$BUNDLE/Contents/MacOS/WritingModel" ]]; then
    codesign --force --sign "${IDENTITY:-${LOCAL_HASH:--}}" "$BUNDLE/Contents/MacOS/WritingModel"
fi
if [ -n "$IDENTITY" ]; then
    codesign --force --sign "$IDENTITY" --identifier io.github.vitorferraz.lineright "$BUNDLE"
    echo "Signed with: $IDENTITY"
elif [ -n "$LOCAL_HASH" ]; then
    codesign --force --sign "$LOCAL_HASH" --identifier io.github.vitorferraz.lineright "$BUNDLE"
    echo "Signed with: Lineright Local Signing ($LOCAL_HASH)"
else
    codesign --force --sign - --identifier io.github.vitorferraz.lineright "$BUNDLE"
    echo "WARNING: no \"Apple Development\" identity found, signed ad-hoc."
    echo "WARNING: macOS ties the Accessibility grant to this exact build. After every rebuild, re-enable"
    echo "         Lineright in System Settings > Privacy & Security > Accessibility"
    echo "         (remove it with '-' and add it again if the toggle has no effect)."
fi
codesign --verify --verbose=1 "$BUNDLE"
echo "Built $APP_DIR/$BUNDLE"
