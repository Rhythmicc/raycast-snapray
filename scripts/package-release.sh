#!/usr/bin/env bash
set -euo pipefail

TAG="${1:-v1.0.0}"
VERSION="${TAG#v}"

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
NATIVE_DIR="$ROOT_DIR/native"
ICON_PNG="$ROOT_DIR/assets/extension-icon.png"
OUT_DIR="$ROOT_DIR/release-artifacts"

STAGE_DIR="$(mktemp -d)"
trap 'rm -rf "$STAGE_DIR"' EXIT

echo "==> Running Swift unit tests..."
(cd "$NATIVE_DIR" && swift test)

echo "==> Building Universal (arm64 + x86_64) SnapRayHelper release binary..."
(cd "$NATIVE_DIR" && swift build -c release --arch arm64 --arch x86_64)
BIN_DIR="$(cd "$NATIVE_DIR" && swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"
BIN_PATH="$BIN_DIR/SnapRayHelper"

if [[ ! -x "$BIN_PATH" ]]; then
  echo "Error: Universal binary not found at $BIN_PATH" >&2
  exit 1
fi

ARCH_INFO="$(file "$BIN_PATH")"
echo "Binary info: $ARCH_INFO"
if [[ "$ARCH_INFO" != *"arm64"* || "$ARCH_INFO" != *"x86_64"* ]]; then
  echo "Error: Expected universal binary containing both arm64 and x86_64 slices." >&2
  exit 1
fi

echo "==> Assembling SnapRayHelper.app ($TAG)..."
APP_PATH="$STAGE_DIR/SnapRayHelper.app"
mkdir -p "$APP_PATH/Contents/MacOS" "$APP_PATH/Contents/Resources"
cp "$BIN_PATH" "$APP_PATH/Contents/MacOS/SnapRayHelper"
chmod +x "$APP_PATH/Contents/MacOS/SnapRayHelper"

if [[ -f "$ICON_PNG" ]] && command -v sips >/dev/null 2>&1 && command -v iconutil >/dev/null 2>&1; then
  TMP_ICONSET="$STAGE_DIR/AppIcon.iconset"
  mkdir -p "$TMP_ICONSET"
  sips -z 16 16     "$ICON_PNG" --out "$TMP_ICONSET/icon_16x16.png" >/dev/null
  sips -z 32 32     "$ICON_PNG" --out "$TMP_ICONSET/icon_16x16@2x.png" >/dev/null
  sips -z 32 32     "$ICON_PNG" --out "$TMP_ICONSET/icon_32x32.png" >/dev/null
  sips -z 64 64     "$ICON_PNG" --out "$TMP_ICONSET/icon_32x32@2x.png" >/dev/null
  sips -z 128 128   "$ICON_PNG" --out "$TMP_ICONSET/icon_128x128.png" >/dev/null
  sips -z 256 256   "$ICON_PNG" --out "$TMP_ICONSET/icon_128x128@2x.png" >/dev/null
  sips -z 256 256   "$ICON_PNG" --out "$TMP_ICONSET/icon_256x256.png" >/dev/null
  sips -z 512 512   "$ICON_PNG" --out "$TMP_ICONSET/icon_256x256@2x.png" >/dev/null
  sips -z 512 512   "$ICON_PNG" --out "$TMP_ICONSET/icon_512x512.png" >/dev/null
  iconutil -c icns "$TMP_ICONSET" -o "$APP_PATH/Contents/Resources/AppIcon.icns" || true
fi

cat > "$APP_PATH/Contents/Info.plist" << EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleDevelopmentRegion</key>
  <string>zh_CN</string>
  <key>CFBundleDisplayName</key>
  <string>SnapRayHelper</string>
  <key>CFBundleExecutable</key>
  <string>SnapRayHelper</string>
  <key>CFBundleIconFile</key>
  <string>AppIcon</string>
  <key>CFBundleIdentifier</key>
  <string>com.snapray.helper</string>
  <key>CFBundleInfoDictionaryVersion</key>
  <string>6.0</string>
  <key>CFBundleName</key>
  <string>SnapRayHelper</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>CFBundleShortVersionString</key>
  <string>${VERSION}</string>
  <key>CFBundleVersion</key>
  <string>1</string>
  <key>LSMinimumSystemVersion</key>
  <string>14.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSHighResolutionCapable</key>
  <true/>
  <key>NSScreenCaptureUsageDescription</key>
  <string>SnapRayHelper needs Screen Recording permission to capture selected screen regions and record MP4 videos.</string>
  <key>NSAccessibilityUsageDescription</key>
  <string>SnapRayHelper uses Accessibility permission to detect and auto-snap to UI elements inside application windows.</string>
  <key>CFBundleURLTypes</key>
  <array>
    <dict>
      <key>CFBundleURLName</key>
      <string>com.snapray.helper.url</string>
      <key>CFBundleURLSchemes</key>
      <array>
        <string>snapray</string>
      </array>
    </dict>
  </array>
</dict>
</plist>
EOF

plutil -lint "$APP_PATH/Contents/Info.plist"

SIGN_IDENTITY="${SNAPRAY_SIGN_IDENTITY:--}"
echo "==> Signing SnapRayHelper.app (identity: $SIGN_IDENTITY)..."
codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_PATH"
codesign --verify --deep --strict "$APP_PATH"

echo "==> Building pre-compiled Raycast extension..."
EXT_STAGE="$STAGE_DIR/snapray"
mkdir -p "$EXT_STAGE"
(cd "$ROOT_DIR" && npx ray build -e dist -o "$EXT_STAGE" --non-interactive)

for req_file in capture.js history.js setup.js package.json assets/extension-icon.png; do
  if [[ ! -f "$EXT_STAGE/$req_file" ]]; then
    echo "Error: Missing expected Raycast build output: $EXT_STAGE/$req_file" >&2
    ls -la "$EXT_STAGE" >&2
    exit 1
  fi
done

echo "==> Packaging release archives in $OUT_DIR..."
rm -rf "$OUT_DIR"
mkdir -p "$OUT_DIR"

HELPER_ZIP="SnapRayHelper-${TAG}-macos-universal.zip"
EXT_ZIP="SnapRay-${TAG}-raycast-extension.zip"

ditto -c -k --sequesterRsrc --keepParent "$APP_PATH" "$OUT_DIR/$HELPER_ZIP"
ditto -c -k --keepParent "$EXT_STAGE" "$OUT_DIR/$EXT_ZIP"

(
  cd "$OUT_DIR"
  shasum -a 256 "$HELPER_ZIP" "$EXT_ZIP" > SHA256SUMS.txt
  shasum -a 256 -c SHA256SUMS.txt
)

echo "==> Release artifacts ready:"
ls -lh "$OUT_DIR"
