#!/bin/bash
# Build build/tagup.app: a tiny background app bundle around the universal
# (arm64 + x86_64) tagup binary. The bundle is only there so macOS shows the
# tagup icon and name on the Touch ID dialog; it never shows in the Dock.
#
# Signed with the hardened runtime, so dyld ignores DYLD_* injection and other
# processes running as the same user can't attach a debugger to it.
# Compiles with swiftc directly (one module) so it works with only the Command
# Line Tools. `swift build` / scripts/test.sh use Package.swift.
#
# SNAPSHOTS=1 builds build/snapshots/tagup.app with the demo data and the
# `ui-snapshot` command (see scripts/screenshots.sh). Release builds leave them out.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/build"
FLAGS=()
if [ "${SNAPSHOTS:-0}" = 1 ]; then OUT="$ROOT/build/snapshots"; FLAGS=(-D TAGUP_SNAPSHOTS); fi
APP="$OUT/tagup.app"
BIN="$APP/Contents/MacOS/tagup"
VERSION="$(sed -n 's/^let version = "\(.*\)"/\1/p' "$ROOT/Sources/tagup/main.swift")"
BUNDLE_ID="$(sed -n 's/.*static let id = "\(.*\)"/\1/p' "$ROOT/Sources/TagupCore/Identity.swift")"
SOURCES=("$ROOT"/Sources/TagupCore/*.swift "$ROOT"/Sources/tagup/*.swift)

rm -rf -- "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
for arch in arm64 x86_64; do
  swiftc -O -swift-version 5 -module-name tagup ${FLAGS[@]+"${FLAGS[@]}"} \
    -target "$arch-apple-macos13" "${SOURCES[@]}" -o "$OUT/tagup-$arch"
done
lipo -create "$OUT/tagup-arm64" "$OUT/tagup-x86_64" -output "$BIN"
rm -f -- "$OUT/tagup-arm64" "$OUT/tagup-x86_64"
cp "$ROOT/assets/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>$BUNDLE_ID</string>
  <key>CFBundleName</key><string>tagup</string>
  <key>CFBundleDisplayName</key><string>tagup</string>
  <key>CFBundleExecutable</key><string>tagup</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>$VERSION</string>
  <key>CFBundleVersion</key><string>$VERSION</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSHumanReadableCopyright</key><string>MIT License</string>
</dict>
</plist>
PLIST

# Ad-hoc signature, hardened runtime, no entitlements (so no get-task-allow and
# no allow-dyld-environment-variables). Set SIGN_IDENTITY for Developer ID builds.
codesign --force --options runtime --timestamp=none -s "${SIGN_IDENTITY:--}" "$APP"
codesign --verify --strict --deep "$APP"
SIGINFO="$(codesign -dv "$BIN" 2>&1)"
if [[ "$SIGINFO" != *"flags="*"runtime"* ]]; then
  echo "build failed: hardened runtime flag missing" >&2
  exit 1
fi
echo "    built $APP ($(lipo -archs "$BIN"), v$VERSION, hardened runtime)"
