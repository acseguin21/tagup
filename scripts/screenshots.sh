#!/bin/bash
# Render every screen of the app, in light and dark, with made-up data.
#
#   ./scripts/screenshots.sh [folder]     default: build/screenshots
#
# Uses a separate build that includes the demo data (SNAPSHOTS=1). The README
# images in docs/screenshots are a few of these, copied over by hand.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SNAPSHOTS=1 "$ROOT/scripts/build.sh"
"$ROOT/build/snapshots/tagup.app/Contents/MacOS/tagup" ui-snapshot --demo "${1:-$ROOT/build/screenshots}"
