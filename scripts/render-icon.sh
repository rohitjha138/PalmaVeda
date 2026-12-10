#!/bin/sh
# Renders BlinkingEyesLogoView into the iOS app icon, so the icon and the in-app mascot never drift apart.
set -eu
cd "$(dirname "$0")/.."
OUT=PalmaVeda-iOS/Assets.xcassets/AppIcon.appiconset/AppIcon.png
TMP=$(mktemp -d)
(cd SharedKit && swift build -q)
swiftc -parse-as-library -I SharedKit/.build/debug/Modules SharedKit/.build/debug/SharedKit.build/*.o \
  scripts/render-icon.swift -o "$TMP/render"
"$TMP/render" "$TMP/icon.png"
# iOS icons must not have an alpha channel.
sips -s format jpeg "$TMP/icon.png" --out "$TMP/icon.jpg" >/dev/null
sips -s format png "$TMP/icon.jpg" --out "$OUT" >/dev/null
echo "Wrote $OUT"
