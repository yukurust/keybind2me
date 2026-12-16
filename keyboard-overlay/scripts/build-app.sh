#!/usr/bin/env bash
#
# Builds a self-contained, ad-hoc signed KeyOverlay.app bundle plus release
# artifacts (zip / dmg).
#
#   scripts/build-app.sh                 # release build -> dist/KeyOverlay.app
#   CONFIGURATION=debug scripts/build-app.sh
#   DIST_DIR=/path/to/out scripts/build-app.sh
#
# Environment:
#   CONFIGURATION  SwiftPM configuration (default: release)
#   DIST_DIR       Output directory for KeyOverlay.app and artifacts (default: <repo>/dist)
#   APP_NAME       Bundle name without .app (default: KeyOverlay)
#   VERSION        CFBundleShortVersionString override (also used in artifact names)
#   BUILD_NUMBER   CFBundleVersion override
#   MAKE_DMG       Set to 0 to skip dist/KeyOverlay-<version>.dmg (default: 1)
#   VERIFY_APP     Set to 0 to skip codesign/zip extraction verification (default: 1)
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
MAKE_DMG="${MAKE_DMG:-1}"
VERIFY_APP="${VERIFY_APP:-1}"

CLEANUP_PATHS=()
cleanup() {
    if [[ ${#CLEANUP_PATHS[@]} -gt 0 ]]; then
        rm -rf "${CLEANUP_PATHS[@]}"
    fi
}
trap cleanup EXIT

SWIFT_FLAGS=(-c "$CONFIGURATION")
if [[ "${KEYOVERLAY_DISABLE_SWIFTPM_SANDBOX:-0}" == "1" ]]; then
    SWIFT_FLAGS+=(--disable-sandbox)
fi

ICON_SOURCE="$ROOT_DIR/Resources/AppIcon.icns"
if [[ ! -f "$ICON_SOURCE" ]]; then
    echo "error: app icon not found at $ICON_SOURCE (run scripts/make-icon.sh)" >&2
    exit 1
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
cp "$ICON_SOURCE" "$APP_BUNDLE/Contents/Resources/AppIcon.icns"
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
if [[ "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIconFile' "$APP_BUNDLE/Contents/Info.plist")" != "AppIcon" ]]; then
    echo "error: CFBundleIconFile must be AppIcon" >&2
    exit 1
fi
if [[ ! -s "$APP_BUNDLE/Contents/Resources/AppIcon.icns" ]]; then
    echo "error: AppIcon.icns is missing or empty in the app bundle" >&2
    exit 1
fi

APP_VERSION="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' "$APP_BUNDLE/Contents/Info.plist")"
APP_BUILD="$(/usr/libexec/PlistBuddy -c 'Print :CFBundleVersion' "$APP_BUNDLE/Contents/Info.plist")"
ZIP_PATH="$DIST_DIR/$APP_NAME-$APP_VERSION.zip"
DMG_PATH="$DIST_DIR/$APP_NAME-$APP_VERSION.dmg"

echo "==> Ad-hoc signing (no Developer ID, no notarization)"
# Sign the nested resource bundle first, then the enclosing app. Ad-hoc signing
# requires no keychain or Apple Developer account; it is intended for local use.
codesign --force --sign - --timestamp=none "$APP_BUNDLE/Contents/Resources/KeyOverlay_KeyOverlayCore.bundle"
codesign --force --sign - --timestamp=none "$APP_BUNDLE"
if [[ "$VERIFY_APP" == "1" ]]; then
    codesign --verify --deep --strict --verbose=2 "$APP_BUNDLE"
fi

echo "==> Creating release archive $ZIP_PATH"
rm -f "$ZIP_PATH"
ditto -c -k --sequesterRsrc --keepParent "$APP_BUNDLE" "$ZIP_PATH"

if [[ "$VERIFY_APP" == "1" ]]; then
    VERIFY_DIR="$(mktemp -d)"
    CLEANUP_PATHS+=("$VERIFY_DIR")
    echo "==> Verifying extracted zip in $VERIFY_DIR"
    ditto -x -k "$ZIP_PATH" "$VERIFY_DIR"
    EXTRACTED="$VERIFY_DIR/$APP_NAME.app"
    test -x "$EXTRACTED/Contents/MacOS/KeyOverlay"
    test -s "$EXTRACTED/Contents/Resources/AppIcon.icns"
    codesign --verify --deep --strict "$EXTRACTED"
    plutil -lint "$EXTRACTED/Contents/Info.plist" >/dev/null
    echo "    extracted app OK (version $APP_VERSION build $APP_BUILD)"
fi

if [[ "$MAKE_DMG" == "1" ]]; then
    command -v hdiutil >/dev/null 2>&1 || { echo "error: hdiutil not found" >&2; exit 1; }
    echo "==> Creating $DMG_PATH"
    rm -f "$DMG_PATH"
    STAGE_PARENT="$(mktemp -d)"
    CLEANUP_PATHS+=("$STAGE_PARENT")
    STAGE_DIR="$STAGE_PARENT/dmg"
    mkdir -p "$STAGE_DIR"
    cp -R "$APP_BUNDLE" "$STAGE_DIR/$APP_NAME.app"
    ln -s /Applications "$STAGE_DIR/Applications"
    hdiutil create -quiet -volname "$APP_NAME" -srcfolder "$STAGE_DIR" -ov -format UDZO "$DMG_PATH"
    if [[ "$VERIFY_APP" == "1" ]]; then
        hdiutil verify -quiet "$DMG_PATH"
    fi
fi

echo "==> Done"
echo "App bundle : $APP_BUNDLE"
echo "Version    : $APP_VERSION ($APP_BUILD)"
echo "Icon       : $APP_BUNDLE/Contents/Resources/AppIcon.icns"
echo "Executable : $APP_BUNDLE/Contents/MacOS/KeyOverlay"
echo "Zip        : $ZIP_PATH ($(du -h "$ZIP_PATH" | awk '{print $1}'))"
if [[ "$MAKE_DMG" == "1" ]]; then
    echo "DMG        : $DMG_PATH ($(du -h "$DMG_PATH" | awk '{print $1}'))"
fi
echo "Launch     : open \"$APP_BUNDLE\""
