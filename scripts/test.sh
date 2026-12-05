#!/bin/bash
# Run the unit tests. Works with only the Command Line Tools installed (no Xcode),
# by pointing SwiftPM at the CLT copy of the Swift Testing framework.
set -euo pipefail
cd "$(dirname "$0")/.."
CLT=/Library/Developer/CommandLineTools/Library/Developer
EXTRA=()
if [ -d "$CLT/Frameworks/Testing.framework" ] && ! xcode-select -p | grep -q Xcode.app; then
  EXTRA=(-Xswiftc -F -Xswiftc "$CLT/Frameworks" -Xlinker -F -Xlinker "$CLT/Frameworks"
         -Xlinker -rpath -Xlinker "$CLT/Frameworks" -Xlinker -rpath -Xlinker "$CLT/usr/lib")
fi
swift test "${EXTRA[@]}" "$@"
