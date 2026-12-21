#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/HiveDeck.app"
DMG_STAGING="$DIST_DIR/dmg-staging"
DMG_PATH="$DIST_DIR/HiveDeck.dmg"

echo "=== Building HiveDeck release binaries (-j2 to respect swap cap) ==="
cd "$ROOT_DIR"
swift build -c release -j 2 --product HiveDeckApp
swift build -c release -j 2 --product HiveDeckPeerCLI

BIN_DIR="$(swift build -c release --show-bin-path)"
rm -rf "$APP_DIR" "$DMG_STAGING" "$DMG_PATH" "$DMG_PATH.sha256"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Helpers" "$APP_DIR/Contents/Resources"

cp "$BIN_DIR/HiveDeckApp" "$APP_DIR/Contents/MacOS/HiveDeck"
cp "$BIN_DIR/HiveDeckPeerCLI" "$APP_DIR/Contents/Helpers/HiveDeckPeerCLI"
chmod +x "$APP_DIR/Contents/MacOS/HiveDeck" "$APP_DIR/Contents/Helpers/HiveDeckPeerCLI"

cat > "$APP_DIR/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>HiveDeck</string>
    <key>CFBundleExecutable</key>
    <string>HiveDeck</string>
    <key>CFBundleIdentifier</key>
    <string>com.hivedeck.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>HiveDeck</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSLocalNetworkUsageDescription</key>
    <string>HiveDeck discovers and pairs nearby Apple Silicon Macs over Thunderbolt, Ethernet, or Wi-Fi using 6-digit TLS-pinned codes.</string>
    <key>NSBonjourServices</key>
    <array>
        <string>_hivedeck._tcp</string>
    </array>
</dict>
</plist>
PLIST

echo "=== Ad-hoc codesigning HiveDeck.app (zero password prompts) ==="
codesign --force --deep --sign - "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"

echo "=== Creating drag-to-Applications HiveDeck.dmg ==="
mkdir -p "$DMG_STAGING"
cp -R "$APP_DIR" "$DMG_STAGING/HiveDeck.app"
ln -s /Applications "$DMG_STAGING/Applications"

hdiutil create \
    -volname "HiveDeck" \
    -srcfolder "$DMG_STAGING" \
    -ov \
    -format UDZO \
    "$DMG_PATH"

shasum -a 256 "$DMG_PATH" | tee "$DMG_PATH.sha256"
ls -lh "$DMG_PATH"
