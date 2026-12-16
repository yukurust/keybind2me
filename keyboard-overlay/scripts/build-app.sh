#!/usr/bin/env bash
#
# Builds a self-contained, ad-hoc signed KeyOverlay.app bundle.
#
#   scripts/build-app.sh                 # release build -> dist/KeyOverlay.app
#   CONFIGURATION=debug scripts/build-app.sh
#   DIST_DIR=/path/to/out scripts/build-app.sh
#
# Environment:
#   CONFIGURATION  SwiftPM configuration (default: release)
#   DIST_DIR       Output directory for KeyOverlay.app (default: <repo>/dist)
#   APP_NAME       Bundle name without .app (default: KeyOverlay)
#   VERSION        CFBundleShortVersionString override
#   BUILD_NUMBER   CFBundleVersion override
#   SWIFT_BIN      Swift binary (default: swift)
#   KEYOVERLAY_DISABLE_SWIFTPM_SANDBOX=1
#                  Pass --disable-sandbox to SwiftPM. Useful on machines where
#                  the toolchain's nested sandbox is unavailable (CI/containers).
#
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
CONFIGURATION="${CONFIGURATION:-release}"
DIST_DIR="${DIST_DIR:-$ROOT_DIR/dist}"
APP_NAME="${APP_NAME:-KeyOverlay}"
APP_BUNDLE="$DIST_DIR/$APP_NAME.app"
SWIFT_BIN="${SWIFT_BIN:-swift}"
VERSION="${VERSION:-}"
BUILD_NUMBER="${BUILD_NUMBER:-}"

SWIFT_FLAGS=(-c "$CONFIGURATION")
if [[ "${KEYOVERLAY_DISABLE_SWIFTPM_SANDBOX:-0}" == "1" ]]; then
    SWIFT_FLAGS+=(--disable-sandbox)
fi

echo "==> Building $APP_NAME ($CONFIGURATION)"
"$SWIFT_BIN" build "${SWIFT_FLAGS[@]}" --package-path "$ROOT_DIR"

BIN_PATH="$("$SWIFT_BIN" build "${SWIFT_FLAGS[@]}" --package-path "$ROOT_DIR" --show-bin-path)"
EXECUTABLE="$BIN_PATH/KeyOverlay"
RESOURCE_BUNDLE="$BIN_PATH/KeyOverlay_KeyOverlayCore.bundle"

if [[ ! -x "$EXECUTABLE" ]]; then
    echo "error: executable not found at $EXECUTABLE" >&2
    exit 1
fi
if [[ ! -d "$RESOURCE_BUNDLE" ]]; then
    echo "error: resource bundle not found at $RESOURCE_BUNDLE" >&2
    exit 1
fi

echo "==> Assembling $APP_BUNDLE"
mkdir -p "$DIST_DIR"
rm -rf "$APP_BUNDLE"
mkdir -p "$APP_BUNDLE/Contents/MacOS" "$APP_BUNDLE/Contents/Resources"

cp "$EXECUTABLE" "$APP_BUNDLE/Contents/MacOS/KeyOverlay"
chmod 755 "$APP_BUNDLE/Contents/MacOS/KeyOverlay"
cp -R "$RESOURCE_BUNDLE" "$APP_BUNDLE/Contents/Resources/KeyOverlay_KeyOverlayCore.bundle"
cp "$ROOT_DIR/scripts/Info.plist" "$APP_BUNDLE/Contents/Info.plist"
printf 'APPL????' > "$APP_BUNDLE/Contents/PkgInfo"

if [[ -n "$VERSION" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleShortVersionString $VERSION" "$APP_BUNDLE/Contents/Info.plist"
fi
if [[ -n "$BUILD_NUMBER" ]]; then
    /usr/libexec/PlistBuddy -c "Set :CFBundleVersion $BUILD_NUMBER" "$APP_BUNDLE/Contents/Info.plist"
fi

plutil -lint "$APP_BUNDLE/Contents/Info.plist" >/dev/null

# Confirm the required agent-app keys survived any template changes.
if [[ "$(/usr/libexec/PlistBuddy -c 'Print :LSUIElement' "$APP_BUNDLE/Contents/Info.plist")" != "true" ]]; then
    echo "error: LSUIElement must be true (menu bar agent, no Dock icon)" >&2
    exit 1
fi

echo "==> Ad-hoc signing (no Developer ID, no notarization)"
# Sign the nested resource bundle first, then the enclosing app. Ad-hoc signing
# requires no keychain or Apple Developer account; it is intended for local use.
codesign --force --sign - --timestamp=none "$APP_BUNDLE/Contents/Resources/KeyOverlay_KeyOverlayCore.bundle"
codesign --force --sign - --timestamp=none "$APP_BUNDLE"
codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"

echo "==> Done"
echo "App bundle : $APP_BUNDLE"
echo "Executable : $APP_BUNDLE/Contents/MacOS/KeyOverlay"
echo "Info.plist : $APP_BUNDLE/Contents/Info.plist (LSUIElement=$(/usr/libexec/PlistBuddy -c 'Print :LSUIElement' "$APP_BUNDLE/Contents/Info.plist"))"
echo "Launch     : open \"$APP_BUNDLE\""
