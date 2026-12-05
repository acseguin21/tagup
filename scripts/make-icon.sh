#!/bin/bash
# Regenerate assets/AppIcon.icns (and assets/icon-512.png) from assets/icon.svg.
# Only needed after changing the icon; the .icns is committed so builds don't
# depend on this. Uses AppKit (scripts/render-svg.swift) and iconutil.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
WORK="$(mktemp -d)"
trap 'rm -rf "$WORK"' EXIT
SET="$WORK/AppIcon.iconset"
mkdir -p "$SET"

# Quick Look (qlmanage) renders SVGs small in a corner, so draw with AppKit instead.
swiftc -O "$ROOT/scripts/render-svg.swift" -o "$WORK/render-svg"
render() {  # size -> $WORK/<size>.png, with the standard macOS icon margin
  "$WORK/render-svg" "$ROOT/assets/icon.svg" "$WORK/$1.png" "$1" 0.1
}
for s in 16 32 64 128 256 512 1024; do render "$s"; done

cp "$WORK/16.png"   "$SET/icon_16x16.png"
cp "$WORK/32.png"   "$SET/icon_16x16@2x.png"
cp "$WORK/32.png"   "$SET/icon_32x32.png"
cp "$WORK/64.png"   "$SET/icon_32x32@2x.png"
cp "$WORK/128.png"  "$SET/icon_128x128.png"
cp "$WORK/256.png"  "$SET/icon_128x128@2x.png"
cp "$WORK/256.png"  "$SET/icon_256x256.png"
cp "$WORK/512.png"  "$SET/icon_256x256@2x.png"
cp "$WORK/512.png"  "$SET/icon_512x512.png"
cp "$WORK/1024.png" "$SET/icon_512x512@2x.png"

iconutil -c icns "$SET" -o "$ROOT/assets/AppIcon.icns"
"$WORK/render-svg" "$ROOT/assets/icon.svg" "$ROOT/assets/icon-512.png" 512  # full bleed, for the README and social image
echo "    wrote assets/AppIcon.icns and assets/icon-512.png"
