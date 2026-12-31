#!/bin/bash
# Turns a 1024x1024 PNG into Assets/AppIcon.icns (build-app.sh picks it up).
# The optional second PNG, with bolder shapes, is used at 16 and 32 px.
# Usage: scripts/make-icns.sh Assets/AppIcon-1024.png Assets/AppIcon-small-1024.png
# Both are exports of design/app-icon/lines-check.svg and lines-check-small.svg.
set -euo pipefail
SRC="${1:?usage: make-icns.sh <1024x1024.png> [small-1024x1024.png]}"
SMALL="${2:-$SRC}"
APP_DIR="$(cd "$(dirname "$0")/.." && pwd)"
SET="$(mktemp -d)/AppIcon.iconset"
mkdir -p "$SET" "$APP_DIR/Assets"
for s in 16 32 128 256 512; do
    for px in $s $((s * 2)); do
        name="icon_${s}x${s}"; [ "$px" = "$s" ] || name="$name@2x"
        from="$SRC"; [ "$px" -gt 32 ] || from="$SMALL"
        sips -z "$px" "$px" "$from" --out "$SET/$name.png" >/dev/null
    done
done
iconutil -c icns "$SET" -o "$APP_DIR/Assets/AppIcon.icns"
echo "Wrote $APP_DIR/Assets/AppIcon.icns"
