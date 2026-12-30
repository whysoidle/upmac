#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT_DIR"

export PATH="$HOME/.cargo/bin:$PATH"

VERSION="$(sed -n 's/^version = "\(.*\)"/\1/p' Cargo.toml | head -n 1)"
BUILD_NUM="$(tr -d '[:space:]' < BUILD 2>/dev/null || echo "1")"
ARCH="$(uname -m)"

echo "Building UpMac v${VERSION} (build ${BUILD_NUM}, ${ARCH})..."
cargo build --release

APP_DIR="$ROOT_DIR/dist/UpMac.app"
rm -rf "$APP_DIR"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp "$ROOT_DIR/target/release/upmac" "$APP_DIR/Contents/MacOS/upmac"
chmod +x "$APP_DIR/Contents/MacOS/upmac"

# Compile Apple HIG Liquid Glass AppIcon.icon via Xcode actool -> Assets.car + AppIcon.icns.
# Falls back to scripts/make_icon.py only if actool is unavailable or blocked.
ICON_COMPILED=0
if [ -d "$ROOT_DIR/assets/AppIcon.icon" ] && xcrun --find actool >/dev/null 2>&1; then
    PARTIAL_PLIST="$(mktemp /tmp/upmac-icon-plist.XXXXXX)"
    if xcrun actool "$ROOT_DIR/assets/AppIcon.icon" \
        --compile "$APP_DIR/Contents/Resources" \
        --output-format human-readable-text \
        --notices --warnings --errors \
        --output-partial-info-plist "$PARTIAL_PLIST" \
        --app-icon AppIcon \
        --include-all-app-icons \
        --enable-on-demand-resources NO \
        --development-region ru \
        --target-device mac \
        --minimum-deployment-target 13.0 \
        --platform macosx >/dev/null 2>&1; then
        ICON_COMPILED=1
        echo "Compiled Liquid Glass AppIcon.icon -> Assets.car + AppIcon.icns"
    fi
    rm -f "$PARTIAL_PLIST"
fi

if [ "$ICON_COMPILED" -eq 0 ] && [ -f "$ROOT_DIR/scripts/make_icon.py" ]; then
    echo "Falling back to make_icon.py for AppIcon.icns..."
    python3 "$ROOT_DIR/scripts/make_icon.py" "$APP_DIR/Contents/Resources/AppIcon.icns" || true
fi

ICON_KEYS=""
if [ -f "$APP_DIR/Contents/Resources/AppIcon.icns" ]; then
    ICON_KEYS="    <key>CFBundleIconFile</key>
    <string>AppIcon</string>"
fi
if [ -f "$APP_DIR/Contents/Resources/Assets.car" ]; then
    ICON_KEYS="${ICON_KEYS}
    <key>CFBundleIconName</key>
    <string>AppIcon</string>"
fi

cat > "$APP_DIR/Contents/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>ru</string>
    <key>CFBundleExecutable</key>
    <string>upmac</string>
    <key>CFBundleIdentifier</key>
    <string>local.upmac.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>UpMac</string>
    <key>CFBundleDisplayName</key>
    <string>UpMac</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${BUILD_NUM}</string>
${ICON_KEYS}
    <key>LSMinimumSystemVersion</key>
    <string>13.0</string>
    <key>LSUIElement</key>
    <false/>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
EOF

# Ad-hoc codesign so macOS LaunchServices & notifications work smoothly.
codesign --force --deep --sign - "$APP_DIR" 2>/dev/null || true

ZIP_PATH="$ROOT_DIR/dist/UpMac-${VERSION}-macos-${ARCH}.zip"
rm -f "$ZIP_PATH"
ditto -c -k --sequesterRsrc --keepParent "$APP_DIR" "$ZIP_PATH"

BIN_SIZE="$(ls -lh "$APP_DIR/Contents/MacOS/upmac" | awk '{print $5}')"
echo "Done: $APP_DIR (binary size: $BIN_SIZE)"
echo "Archive: $ZIP_PATH"
