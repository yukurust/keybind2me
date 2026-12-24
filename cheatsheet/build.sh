#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export MACOSX_DEPLOYMENT_TARGET=14.0
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
app="$tmp/Keybind2me.app"
mkdir -p "$app/Contents/MacOS"
mkdir -p "$tmp/AppIcon.iconset" "$app/Contents/Resources"
xcrun swift Icon.swift "$tmp/AppIcon.iconset"
iconutil -c icns "$tmp/AppIcon.iconset" -o "$app/Contents/Resources/AppIcon.icns"
cp Info.plist "$app/Contents/"
sources=(cheatsheet.swift Guide.swift)
if [[ $(uname -m) == arm64 ]]; then
    xcrun clang -O0 -c dock_glass.c -o "$tmp/glass.o"
    sources+=("$tmp/glass.o")
fi
xcrun swiftc -O "${sources[@]}" main.swift -o "$app/Contents/MacOS/Keybind2me"
codesign -fs - "$app"
codesign --verify --strict --verbose "$app"
xcrun swiftc "${sources[@]}" Tests.swift -o "$tmp/tests"
"$tmp/tests"
mkdir -p build
rm -rf build/Keybind2me.app
ditto "$app" build/Keybind2me.app
