#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")"
swift build -c release

APP_DIR="AntigravitySwitcher.app"
CONTENTS_DIR="$APP_DIR/Contents"
MACOS_DIR="$CONTENTS_DIR/MacOS"
RESOURCES_DIR="$CONTENTS_DIR/Resources"

rm -rf "$APP_DIR"
mkdir -p "$MACOS_DIR" "$RESOURCES_DIR"

cp ".build/release/AntigravitySwitcher" "$MACOS_DIR/AntigravitySwitcher"
if [ -f "Resources/AppIcon.icns" ]; then
    cp "Resources/AppIcon.icns" "$RESOURCES_DIR/AppIcon.icns"
fi

cat > "$CONTENTS_DIR/Info.plist" << 'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>zh_CN</string>
    <key>CFBundleExecutable</key>
    <string>AntigravitySwitcher</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.jinfeiqing.AntigravitySwitcher</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>AntiGravity Switcher</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

SIGN_IDENTITY="AntigravitySwitcher Local Signer"
if security find-identity -v -p codesigning | grep -q "$SIGN_IDENTITY"; then
    codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_DIR"
    echo "Built and signed $APP_DIR with '$SIGN_IDENTITY'"
elif [ "${ALLOW_ADHOC_SIGN:-0}" = "1" ]; then
    codesign --force --deep --sign - "$APP_DIR"
    echo "WARNING: Built and ad-hoc signed $APP_DIR (ALLOW_ADHOC_SIGN=1)"
else
    echo "ERROR: Valid signing identity '$SIGN_IDENTITY' not found; refusing silent ad-hoc downgrade." >&2
    echo "Fix certificate trust in Keychain Access, or rerun with ALLOW_ADHOC_SIGN=1 ./build_app.sh" >&2
    exit 1
fi

if [ "${INSTALL_TO_APPLICATIONS:-1}" = "1" ]; then
    TARGET_APP="/Applications/$APP_DIR"
    pkill -x "AntigravitySwitcher" 2>/dev/null || true
    rm -rf "$TARGET_APP"
    ditto "$APP_DIR" "$TARGET_APP"
    echo "Installed $APP_DIR to $TARGET_APP"
fi
