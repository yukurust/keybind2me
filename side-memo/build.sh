#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export MACOSX_DEPLOYMENT_TARGET=14.0
app=build/DockMemo.app
mkdir -p "$app/Contents/"{MacOS,Resources} build/Memo.iconset
plutil -lint Info.plist
cp Info.plist "$app/Contents/"
cp Glass.metal GlassProfile.csv "$app/Contents/Resources/"
xcrun swift Icon.swift
iconutil -c icns build/Memo.iconset -o "$app/Contents/Resources/Memo.icns"
sources=(Memo.swift Dock.swift Views.swift Motion.swift Editor.swift GlassRenderer.swift GlassCapture.swift GlassSettings.swift)
xcrun swiftc -O "${sources[@]}" main.swift -o "$app/Contents/MacOS/DockMemo"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
xcrun swiftc "${sources[@]}" Tests.swift -o build/Tests
build/Tests
