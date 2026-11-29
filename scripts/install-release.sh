#!/usr/bin/env bash
set -euo pipefail

REPO="${SNAPRAY_REPO:-Rhythmicc/raycast-snapray}"
TAG="${SNAPRAY_VERSION:-}"

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "Error: SnapRay only supports macOS (14.0+)." >&2
  exit 1
fi

if [[ -z "$TAG" ]]; then
  echo "==> Resolving latest SnapRay release from GitHub ($REPO)..."
  TAG="$(
    curl -fsSL "https://api.github.com/repos/${REPO}/releases/latest" \
      | sed -n 's/.*"tag_name":[[:space:]]*"\([^"]*\)".*/\1/p' \
      | head -n 1
  )"
fi

if [[ -z "$TAG" ]]; then
  echo "Error: Could not determine latest release tag from GitHub." >&2
  exit 1
fi

BASE_URL="https://github.com/${REPO}/releases/download/${TAG}"
HELPER_ZIP="SnapRayHelper-${TAG}-macos-universal.zip"
EXT_ZIP="SnapRay-${TAG}-raycast-extension.zip"

TMP_DIR="$(mktemp -d)"
trap 'rm -rf "$TMP_DIR"' EXIT

echo "==> Downloading SnapRay ${TAG} release assets..."
curl -fL --progress-bar "${BASE_URL}/${HELPER_ZIP}" -o "$TMP_DIR/$HELPER_ZIP"
curl -fL --progress-bar "${BASE_URL}/${EXT_ZIP}" -o "$TMP_DIR/$EXT_ZIP"
curl -fsSL "${BASE_URL}/SHA256SUMS.txt" -o "$TMP_DIR/SHA256SUMS.txt"

echo "==> Verifying SHA-256 checksums..."
(cd "$TMP_DIR" && shasum -a 256 -c SHA256SUMS.txt)

SUPPORT_DIR="$HOME/Library/Application Support/SnapRay"
APP_PATH="$SUPPORT_DIR/SnapRayHelper.app"
EXT_DIR="$HOME/.config/raycast/extensions/snapray"

# Gracefully stop any running SnapRayHelper before updating
if pgrep -x "SnapRayHelper" >/dev/null 2>&1; then
  echo "==> Stopping running SnapRayHelper..."
  open -g "snapray://quit" >/dev/null 2>&1 || true
  sleep 0.4
  if pgrep -x "SnapRayHelper" >/dev/null 2>&1; then
    pkill -x "SnapRayHelper" || true
    sleep 0.2
  fi
fi

echo "==> Installing SnapRayHelper.app to $APP_PATH..."
mkdir -p "$SUPPORT_DIR"
rm -rf "$APP_PATH"
ditto -x -k "$TMP_DIR/$HELPER_ZIP" "$SUPPORT_DIR"

# Remove download quarantine attribute for ad-hoc signed helper app
xattr -dr com.apple.quarantine "$APP_PATH" 2>/dev/null || true

# Optional: re-sign with user's persistent local code-signing cert if present so TCC persists across updates
SIGN_IDENTITY="${SNAPRAY_SIGN_IDENTITY:-}"
if [[ -z "$SIGN_IDENTITY" ]]; then
  if security find-identity -v -p codesigning 2>/dev/null | grep -q '"SnapRay Local Dev"'; then
    SIGN_IDENTITY="SnapRay Local Dev"
  fi
fi

if [[ -n "$SIGN_IDENTITY" ]]; then
  echo "==> Signing SnapRayHelper.app with local certificate '$SIGN_IDENTITY'..."
  codesign --force --deep --sign "$SIGN_IDENTITY" "$APP_PATH"
fi
codesign --verify --deep --strict "$APP_PATH"

LSREGISTER="/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
if [[ -x "$LSREGISTER" ]]; then
  "$LSREGISTER" -f "$APP_PATH" || true
fi

echo "==> Installing prebuilt Raycast extension to $EXT_DIR..."
mkdir -p "$HOME/.config/raycast/extensions"
rm -rf "$EXT_DIR"
ditto -x -k "$TMP_DIR/$EXT_ZIP" "$HOME/.config/raycast/extensions"

echo ""
echo "✅ SnapRay ${TAG} installed successfully!"
echo "   - Native Helper:     $APP_PATH"
echo "   - Raycast Extension: $EXT_DIR"
echo ""
echo "Next steps:"
echo "  1. Open Raycast (if SnapRay doesn't appear immediately, quit & reopen Raycast)."
echo "  2. Bind a global hotkey in Raycast Settings -> Extensions -> SnapRay -> Capture Region."
echo "  3. Open 'SnapRay -> Permissions & Setup' in Raycast to grant macOS Screen Recording & Accessibility permissions."
