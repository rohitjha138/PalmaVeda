#!/bin/sh
# Renders docs/media/palmaveda-promo.mp4, the vertical explainer video, from scripts/render-promo.swift.
set -e
cd "$(dirname "$0")/.."
TMP=$(mktemp -d)
BIN=$(cd SharedKit && swift build -q && swift build --show-bin-path)
swiftc -parse-as-library -O -I "$BIN" "$BIN/libSharedKit.a" scripts/render-promo.swift -o "$TMP/promo"
mkdir -p docs/media
"$TMP/promo" docs/media/palmaveda-promo.mp4
