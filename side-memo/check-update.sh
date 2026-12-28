#!/bin/bash
# Check both directions, including the requirement macOS recorded for the older build.
set -euo pipefail
check() {
  local requirement
  requirement=$(codesign -d -r- "$1" 2>&1 | sed -n 's/^designated => //p')
  [[ -n "$requirement" ]] || { echo "No stable designated requirement: $1" >&2; exit 1; }
  codesign --verify --strict -R="$requirement" "$2"
}
check "$1" "$2"
check "$2" "$1"
