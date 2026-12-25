#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export MACOSX_DEPLOYMENT_TARGET=14.0
app=build/DockMemo.app
mkdir -p "$app/Contents/"{MacOS,Resources} build/Memo.iconset
plutil -lint Info.plist
cp Info.plist "$app/Contents/"
cp Glass.metal GlassProfile.csv "$app/Contents/Resources/"
# Keep the original 1024 px export of Icon/A-Fold.svg for the largest representation.
icon=Icon/A-Fold.png
for points in 16 32 128 256 512; do
  base="build/Memo.iconset/icon_${points}x${points}"
  sips -Z "$points" "$icon" --out "$base.png" >/dev/null
  if (( points == 512 )); then
    cp "$icon" "$base@2x.png"
  else
    sips -Z "$((points * 2))" "$icon" --out "$base@2x.png" >/dev/null
  fi
done
iconutil -c icns build/Memo.iconset -o "$app/Contents/Resources/Memo.icns"
sources=(Memo.swift Dock.swift Views.swift Browser.swift Motion.swift Editor.swift GlassRenderer.swift GlassCapture.swift GlassSettings.swift)
xcrun swiftc -O "${sources[@]}" main.swift -o "$app/Contents/MacOS/DockMemo"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
xcrun swiftc "${sources[@]}" Tests.swift -o build/Tests
build/Tests
