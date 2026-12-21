#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$ROOT_DIR/dist"
APP_DIR="$DIST_DIR/HiveDeck.app"
DMG_STAGING="$DIST_DIR/dmg-staging"
DMG_PATH="$DIST_DIR/HiveDeck.dmg"

echo "=== Building standalone native mlx-swift HiveDeck release binaries (-j 2 to respect swap cap) ==="
cd "$ROOT_DIR"
swift build -c release -j 2 --product HiveDeckApp
swift build -c release -j 2 --product HiveDeckPeerCLI

BIN_DIR="$(swift build -c release --show-bin-path)"
rm -rf "$APP_DIR" "$DMG_STAGING" "$DMG_PATH" "$DMG_PATH.sha256"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Helpers" "$APP_DIR/Contents/Resources"

cp "$BIN_DIR/HiveDeckApp" "$APP_DIR/Contents/MacOS/HiveDeck"
cp "$BIN_DIR/HiveDeckPeerCLI" "$APP_DIR/Contents/Helpers/HiveDeckPeerCLI"
chmod +x "$APP_DIR/Contents/MacOS/HiveDeck" "$APP_DIR/Contents/Helpers/HiveDeckPeerCLI"

echo "=== Bundling native mlx-swift Metal shader library (mlx.metallib / Cmlx bundle) ==="
METALLIB_FOUND=0
for bundle in "$BIN_DIR"/mlx-swift_Cmlx.bundle "$BIN_DIR"/*.bundle; do
  if [ -d "$bundle" ]; then
    cp -R "$bundle" "$APP_DIR/Contents/Resources/"
    cp -R "$bundle" "$APP_DIR/Contents/MacOS/"
    cp -R "$bundle" "$APP_DIR/Contents/Helpers/"
    echo "Bundled resource bundle: $(basename "$bundle")"
  fi
done

METALLIB_SRC="$(find "$BIN_DIR" "$ROOT_DIR/.build" -maxdepth 6 \( -name "mlx.metallib" -o -name "default.metallib" \) -type f 2>/dev/null | head -n 1 || true)"
if [ -n "$METALLIB_SRC" ] && [ -f "$METALLIB_SRC" ]; then
  cp "$METALLIB_SRC" "$APP_DIR/Contents/Resources/mlx.metallib"
  cp "$METALLIB_SRC" "$APP_DIR/Contents/MacOS/mlx.metallib"
  cp "$METALLIB_SRC" "$APP_DIR/Contents/Helpers/mlx.metallib"
  METALLIB_FOUND=1
  echo "Bundled mlx.metallib from: $METALLIB_SRC ($(ls -lh "$METALLIB_SRC" | awk '{print $5}'))"
fi

if [ "$METALLIB_FOUND" -eq 0 ]; then
  echo "ERROR: mlx.metallib / default.metallib was not found in $BIN_DIR or .build!" >&2
  exit 1
fi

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
    <string>2</string>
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
