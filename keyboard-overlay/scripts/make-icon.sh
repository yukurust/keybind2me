#!/usr/bin/env bash
#
# Regenerates the KeyLens app icon (.icns / 1024 PNG) and menu bar template
# images from the checked-in SVG sources.
#
# Requirements: rsvg-convert (librsvg), sips and iconutil (macOS).
#
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
ICON_SVG="$ROOT_DIR/Resources/IconSources/KeyLensIcon.svg"
MENU_SVG="$ROOT_DIR/Resources/IconSources/KeyLensMenuBarIconTemplate.svg"
BRAND_DIR="$ROOT_DIR/Sources/KeyLensCore/Resources/Branding"

command -v rsvg-convert >/dev/null 2>&1 || { echo "error: rsvg-convert not found" >&2; exit 1; }

mkdir -p "$ROOT_DIR/Resources" "$BRAND_DIR"
rsvg-convert -w 1024 -h 1024 "$ICON_SVG" -o "$ROOT_DIR/Resources/KeyLensIcon-1024.png"
cp "$ROOT_DIR/Resources/KeyLensIcon-1024.png" "$BRAND_DIR/KeyLensIcon-1024.png"

ICONSET_DIR="$(mktemp -d)/KeyLens.iconset"
mkdir -p "$ICONSET_DIR"
trap 'rm -rf "$(dirname "$ICONSET_DIR")"' EXIT
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" "$ROOT_DIR/Resources/KeyLensIcon-1024.png" \
        --out "$ICONSET_DIR/icon_${size}x${size}.png" >/dev/null
    double=$((size * 2))
    sips -z "$double" "$double" "$ROOT_DIR/Resources/KeyLensIcon-1024.png" \
        --out "$ICONSET_DIR/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$ICONSET_DIR" -o "$ROOT_DIR/Resources/KeyLens.icns"

rsvg-convert -w 18 -h 18 "$MENU_SVG" -o "$BRAND_DIR/KeyLensMenuBarIconTemplate.png"
rsvg-convert -w 36 -h 36 "$MENU_SVG" -o "$BRAND_DIR/KeyLensMenuBarIconTemplate@2x.png"
rsvg-convert -w 54 -h 54 "$MENU_SVG" -o "$BRAND_DIR/KeyLensMenuBarIconTemplate@3x.png"

echo "Generated:"
echo "  $ROOT_DIR/Resources/KeyLens.icns"
echo "  $ROOT_DIR/Resources/KeyLensIcon-1024.png"
echo "  $BRAND_DIR/KeyLensMenuBarIconTemplate.png (@2x, @3x)"
