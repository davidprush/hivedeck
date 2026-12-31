#!/bin/zsh
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="${DIST_DIR:-$ROOT_DIR/dist}"
mkdir -p "$DIST_DIR"
APP_DIR="$DIST_DIR/HiveDeck.app"
DMG_STAGING="$DIST_DIR/dmg-staging"
DMG_PATH="${DMG_PATH:-$DIST_DIR/HiveDeck-2.3.1.dmg}"

echo "=== Building standalone native mlx-swift HiveDeck release binaries (-j 2 to respect swap cap) ==="
cd "$ROOT_DIR"
# Release binaries carry no local /Users/... paths: Swift, C and C++ source and debug paths are remapped to ".",
# the build uses its own scratch folder so no cached object from an earlier build keeps an old path, and the
# linked binaries are stripped before they are signed.
SCRATCH_DIR="${SCRATCH_DIR:-$ROOT_DIR/.build-release}"
PATH_MAP_ROOT="$(cd "$ROOT_DIR" && pwd -P)"
REMAP=()
for prefix in "$PATH_MAP_ROOT" "$ROOT_DIR" "$HOME"; do
  REMAP+=(
    -Xswiftc -file-prefix-map -Xswiftc "$prefix=."
    -Xswiftc -debug-prefix-map -Xswiftc "$prefix=."
    -Xcc -ffile-prefix-map="$prefix=." -Xcc -fdebug-prefix-map="$prefix=." -Xcc -fmacro-prefix-map="$prefix=."
    -Xcxx -ffile-prefix-map="$prefix=." -Xcxx -fdebug-prefix-map="$prefix=." -Xcxx -fmacro-prefix-map="$prefix=."
  )
done
swift build -c release -j 2 --scratch-path "$SCRATCH_DIR" "${REMAP[@]}" --product HiveDeckApp
swift build -c release -j 2 --scratch-path "$SCRATCH_DIR" "${REMAP[@]}" --product HiveDeckWorker
swift build -c release -j 2 --scratch-path "$SCRATCH_DIR" "${REMAP[@]}" --product HiveDeckPeerCLI

BIN_DIR="$(swift build -c release --scratch-path "$SCRATCH_DIR" --show-bin-path)"
rm -rf "$APP_DIR" "$DMG_STAGING" "$DMG_PATH" "$DMG_PATH.sha256"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Helpers" "$APP_DIR/Contents/Resources"

cp "$BIN_DIR/HiveDeckApp" "$APP_DIR/Contents/MacOS/HiveDeck"
cp "$BIN_DIR/HiveDeckWorker" "$APP_DIR/Contents/MacOS/HiveDeckWorker"
cp "$BIN_DIR/HiveDeckPeerCLI" "$APP_DIR/Contents/Helpers/HiveDeckPeerCLI"
chmod +x "$APP_DIR/Contents/MacOS/HiveDeck" "$APP_DIR/Contents/MacOS/HiveDeckWorker" "$APP_DIR/Contents/Helpers/HiveDeckPeerCLI"
strip -S -x "$APP_DIR/Contents/MacOS/HiveDeck" "$APP_DIR/Contents/MacOS/HiveDeckWorker" "$APP_DIR/Contents/Helpers/HiveDeckPeerCLI"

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
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIconName</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>com.hivedeck.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>HiveDeck</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>2.3.1</string>
    <key>CFBundleVersion</key>
    <string>221</string>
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


echo "=== Bundling HiveDeck macOS 27 app icon (Icon Composer AppIcon + icns fallback) ==="
ICON_SRC="$ROOT_DIR/Resources/Icons"
ICON_COMPILE_DIR="$DIST_DIR/icon-compile"
rm -rf "$ICON_COMPILE_DIR"
mkdir -p "$ICON_COMPILE_DIR"

if xcrun actool "$ICON_SRC/AppIcon.icon" \
    --compile "$ICON_COMPILE_DIR" \
    --output-format human-readable-text \
    --output-partial-info-plist "$ICON_COMPILE_DIR/partial.plist" \
    --app-icon AppIcon \
    --include-all-app-icons \
    --enable-on-demand-resources NO \
    --development-region en \
    --target-device mac \
    --minimum-deployment-target 15.0 \
    --platform macosx \
    && [ -s "$ICON_COMPILE_DIR/Assets.car" ]; then
  cp "$ICON_COMPILE_DIR/Assets.car" "$APP_DIR/Contents/Resources/Assets.car"
  echo "Compiled Assets.car via actool ($(ls -lh "$APP_DIR/Contents/Resources/Assets.car" | awk '{print $5}'))"
else
  echo "actool compile unavailable or empty; using verified Resources/Icons/Assets.car fallback"
  cp "$ICON_SRC/Assets.car" "$APP_DIR/Contents/Resources/Assets.car"
fi

if [ ! -s "$APP_DIR/Contents/Resources/Assets.car" ]; then
  echo "ERROR: Assets.car is missing or empty" >&2
  exit 1
fi

cp "$ICON_SRC/HiveDeck.icns" "$APP_DIR/Contents/Resources/AppIcon.icns"
if [ ! -s "$APP_DIR/Contents/Resources/AppIcon.icns" ]; then
  echo "ERROR: AppIcon.icns is missing or empty" >&2
  exit 1
fi
echo "Bundled AppIcon.icns ($(ls -lh "$APP_DIR/Contents/Resources/AppIcon.icns" | awk '{print $5}'))"

echo "=== Bundling LICENSE, NOTICE, and LICENSES/ ==="
if [ ! -f "$ROOT_DIR/LICENSE" ] || [ ! -f "$ROOT_DIR/NOTICE" ] || [ ! -d "$ROOT_DIR/LICENSES" ]; then
  echo "ERROR: LICENSE, NOTICE, or LICENSES/ is missing" >&2
  exit 1
fi
cp "$ROOT_DIR/LICENSE" "$APP_DIR/Contents/Resources/LICENSE"
cp "$ROOT_DIR/NOTICE" "$APP_DIR/Contents/Resources/NOTICE"
rm -rf "$APP_DIR/Contents/Resources/LICENSES"
cp -R "$ROOT_DIR/LICENSES" "$APP_DIR/Contents/Resources/LICENSES"
echo "Bundled license files: $(find "$APP_DIR/Contents/Resources/LICENSES" -type f | wc -l | tr -d ' ')"

echo "=== Ad-hoc codesigning HiveDeck.app (zero password prompts) ==="
codesign --force --deep --sign - "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR"
codesign --verify --deep --strict "$APP_DIR/Contents/MacOS/HiveDeckWorker"

echo "=== Creating drag-to-Applications HiveDeck.dmg ==="
mkdir -p "$DMG_STAGING"
cp -R "$APP_DIR" "$DMG_STAGING/HiveDeck.app"
ln -s /Applications "$DMG_STAGING/Applications"

# "hdiutil create" compresses while the volume is still being written, and leaves superseded chunks behind in the file
# (how many depends on timing). Converting the finished image writes only the chunks it uses.
DMG_SCRATCH="$(mktemp -d "$DIST_DIR/dmg-scratch.XXXXXX")"
trap 'rm -rf "$DMG_SCRATCH"' EXIT
hdiutil create \
    -volname "HiveDeck" \
    -srcfolder "$DMG_STAGING" \
    -format UDRO \
    "$DMG_SCRATCH/HiveDeck.dmg"
hdiutil convert "$DMG_SCRATCH/HiveDeck.dmg" -format UDZO -o "$DMG_PATH"
/usr/bin/python3 "$ROOT_DIR/scripts/check_dmg_unreferenced.py" "$DMG_PATH"

shasum -a 256 "$DMG_PATH" | tee "$DMG_PATH.sha256"
ls -lh "$DMG_PATH"
