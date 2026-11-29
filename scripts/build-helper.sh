#!/usr/bin/env bash
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT_DIR="$(cd "$SCRIPT_DIR/.." && pwd)"
NATIVE_DIR="$ROOT_DIR/native"
ICON_PNG="$ROOT_DIR/assets/extension-icon.png"

SUPPORT_DIR="$HOME/Library/Application Support/SnapRay"
APP_PATH="$SUPPORT_DIR/SnapRayHelper.app"
HASH_FILE="$SUPPORT_DIR/.helper-source-hash"

FORCE_REBUILD=0
IF_MISSING=0

for arg in "$@"; do
  case "$arg" in
    --force) FORCE_REBUILD=1 ;;
    --if-missing) IF_MISSING=1 ;;
  esac
done

mkdir -p "$SUPPORT_DIR"

if [[ "$IF_MISSING" -eq 1 && -x "$APP_PATH/Contents/MacOS/SnapRayHelper" ]]; then
  echo "SnapRayHelper.app already exists at $APP_PATH (--if-missing)."
  exit 0
fi

# Compute deterministic source hash so unchanged builds do not needlessly re-sign and reset ad-hoc TCC trust
CURRENT_HASH="$(
  (
    find "$NATIVE_DIR/Sources" -type f -name '*.swift' -print0
    printf '%s\0' "$NATIVE_DIR/Package.swift" "$SCRIPT_DIR/build-helper.sh"
  ) | sort -z | xargs -0 shasum -a 256 | shasum -a 256 | awk '{print $1}'
)"

if [[ "$FORCE_REBUILD" -eq 0 && -x "$APP_PATH/Contents/MacOS/SnapRayHelper" && -f "$HASH_FILE" ]]; then
  PREV_HASH="$(cat "$HASH_FILE" 2>/dev/null || true)"
  if [[ "$PREV_HASH" == "$CURRENT_HASH" ]]; then
    echo "SnapRayHelper.app is already up to date at $APP_PATH (use --force to rebuild)."
    exit 0
  fi
fi

echo "Building SnapRayHelper (release)..."
(cd "$NATIVE_DIR" && swift build -c release)
BIN_PATH="$NATIVE_DIR/.build/release/SnapRayHelper"

if [[ ! -x "$BIN_PATH" ]]; then
  echo "Error: compiled binary not found at $BIN_PATH" >&2
  exit 1
fi

# Gracefully quit any running SnapRayHelper instance before replacing the bundle
if pgrep -x "SnapRayHelper" >/dev/null 2>&1; then
  echo "Stopping running SnapRayHelper..."
  open "snapray://quit" >/dev/null 2>&1 || true
  sleep 0.4
  if pgrep -x "SnapRayHelper" >/dev/null 2>&1; then
    pkill -x "SnapRayHelper" || true
    sleep 0.2
  fi
fi

echo "Assembling $APP_PATH..."
rm -rf "$APP_PATH"
mkdir -p "$APP_PATH/Contents/MacOS" "$APP_PATH/Contents/Resources"
cp "$BIN_PATH" "$APP_PATH/Contents/MacOS/SnapRayHelper"
chmod +x "$APP_PATH/Contents/MacOS/SnapRayHelper"

# Generate AppIcon.icns from extension-icon.png if available
if [[ -f "$ICON_PNG" ]] && command -v sips >/dev/null 2>&1 && command -v iconutil >/dev/null 2>&1; then
  TMP_ICONSET="$(mktemp -d)/AppIcon.iconset"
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
  rm -rf "$(dirname "$TMP_ICONSET")"
fi

cat > "$APP_PATH/Contents/Info.plist" << 'EOF'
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
  <string>1.0.0</string>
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

# Prefer a persistent local code-signing certificate so macOS TCC permissions survive rebuilds.
SIGN_IDENTITY="${SNAPRAY_SIGN_IDENTITY:-}"
if [[ -z "$SIGN_IDENTITY" ]]; then
  if security find-identity -v -p codesigning 2>/dev/null | grep -q '"SnapRay Local Dev"'; then
    SIGN_IDENTITY="SnapRay Local Dev"
  else
    SIGN_IDENTITY="$(security find-identity -v -p codesigning 2>/dev/null | awk -F'"' '/Apple Development/ {print $2; exit}' || true)"
  fi
fi

if [[ -n "$SIGN_IDENTITY" ]]; then
  echo "Signing $APP_PATH with certificate '$SIGN_IDENTITY'..."
  codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_PATH"
else
  echo "Signing $APP_PATH (ad-hoc)..."
  echo "Tip: Create a self-signed Code Signing cert named 'SnapRay Local Dev' in Keychain Access to preserve macOS permissions across rebuilds."
  codesign --force --deep --sign - "$APP_PATH"
fi
codesign --verify --deep --strict "$APP_PATH"

LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [[ -x "$LSREGISTER" ]]; then
  "$LSREGISTER" -f "$APP_PATH" || true
fi

printf '%s\n' "$CURRENT_HASH" > "$HASH_FILE"
echo "SnapRayHelper.app built and installed successfully at $APP_PATH"
