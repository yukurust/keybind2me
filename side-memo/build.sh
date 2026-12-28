#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
export MACOSX_DEPLOYMENT_TARGET=14.0
# Select only valid Apple application identities. Never fall back to ad hoc.
identities=$(security find-identity -v -p codesigning |
  awk '/"Apple Development: |"Developer ID Application: / {print $2}')
identity=${DOCKMEMO_SIGN_IDENTITY-$identities}
if ! [[ "$identity" =~ ^[A-F0-9]{40}$ ]] || ! grep -Fxq "$identity" <<< "$identities"; then
  echo 'Set DOCKMEMO_SIGN_IDENTITY to one valid Apple Development or Developer ID Application SHA-1 from security find-identity -v -p codesigning.' >&2
  exit 1
fi

mkdir -p build
stage=$(mktemp -d build/stage.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
app=$stage/build/DockMemo.app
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
sources=(Memo.swift Dock.swift Views.swift LiquidRibbon.swift Browser.swift Motion.swift Editor.swift GlassRenderer.swift GlassCapture.swift GlassSettings.swift)
xcrun swiftc -O "${sources[@]}" main.swift -o "$app/Contents/MacOS/DockMemo"
codesign --force --sign "$identity" "$app"
codesign --verify --deep --strict -R='anchor apple generic' "$app"
xcrun swiftc "${sources[@]}" Tests.swift -o build/Tests
(cd "$stage" && ../Tests)

installed=/Applications/DockMemo.app
if [[ -e "$installed" ]]; then
  if codesign -dv "$installed" 2>&1 | grep -qx 'Signature=adhoc'; then
    echo 'Migrating from ad hoc signing may require permission again.' >&2
  else
    ./check-update.sh "$installed" "$app"
  fi
fi
rm -rf build/DockMemo.app
mv "$app" build/
