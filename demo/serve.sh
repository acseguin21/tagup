#!/bin/bash
# Serves the demo checkout page at http://127.0.0.1:8765/checkout/ (this Mac only).
set -euo pipefail
cd "$(dirname "$0")"
echo "Demo shop: http://127.0.0.1:8765/checkout/  (Ctrl-C to stop)"
exec python3 -m http.server 8765 --bind 127.0.0.1
