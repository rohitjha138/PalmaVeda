#!/bin/sh
# Renders PalmaVedaMark into the iOS app icon, so the icon and the in-app mark never drift apart.
set -eu
cd "$(dirname "$0")/.."
OUT=PalmaVeda-iOS/Assets.xcassets/AppIcon.appiconset/AppIcon.png
TMP=$(mktemp -d)
BIN=$(cd SharedKit && swift build -q && swift build --show-bin-path)
swiftc -parse-as-library -I "$BIN" "$BIN/libSharedKit.a" scripts/render-icon.swift -o "$TMP/render"
"$TMP/render" "$TMP/icon.png"
# iOS icons must not have an alpha channel.
sips -s format jpeg "$TMP/icon.png" --out "$TMP/icon.jpg" >/dev/null
sips -s format png "$TMP/icon.jpg" --out "$OUT" >/dev/null
echo "Wrote $OUT"
