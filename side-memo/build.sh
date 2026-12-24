#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export MACOSX_DEPLOYMENT_TARGET=14.0
app=build/DockMemo.app
mkdir -p "$app/Contents/"{MacOS,Resources} build/Memo.iconset
plutil -lint Info.plist
cp Info.plist "$app/Contents/"
xcrun swift Icon.swift
iconutil -c icns build/Memo.iconset -o "$app/Contents/Resources/Memo.icns"
xcrun swiftc Memo.swift Dock.swift Views.swift Motion.swift Editor.swift main.swift -o "$app/Contents/MacOS/DockMemo"
codesign --force --sign - "$app"
codesign --verify --deep --strict "$app"
xcrun swiftc Memo.swift Dock.swift Views.swift Motion.swift Editor.swift Tests.swift -o build/Tests
build/Tests
