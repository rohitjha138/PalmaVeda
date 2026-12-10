#!/bin/sh
# Builds PalmaVeda.app and PalmaVeda.dmg into dist/ using only the Command Line Tools (no Xcode needed).
# Ad-hoc signed by default. Set SIGN_IDENTITY="Developer ID Application: …" to sign for distribution.
set -eu
cd "$(dirname "$0")/.."
VERSION=${VERSION:-0.1.0}
APP=dist/PalmaVeda.app

# One build per arch, then lipo: `--arch a --arch b` needs full Xcode.
BINS=""
TMP=$(mktemp -d)
for ARCH in arm64 x86_64; do
  (cd PalmaVeda-macOS && swift build -c release --triple "$ARCH-apple-macosx14.0")
  # copy out now: newer toolchains reuse one output folder for every arch
  cp "$(cd PalmaVeda-macOS && swift build -c release --triple "$ARCH-apple-macosx14.0" --show-bin-path)/PalmaVedaHost" "$TMP/$ARCH"
  BINS="$BINS $TMP/$ARCH"
done

rm -rf dist && mkdir -p "$APP/Contents/MacOS"
lipo -create $BINS -output "$APP/Contents/MacOS/PalmaVeda"
rm -r "$TMP"
sed -e 's/$(EXECUTABLE_NAME)/PalmaVeda/' -e 's/$(PRODUCT_BUNDLE_IDENTIFIER)/io.github.rohitjha138.palmaveda.host/' \
    -e "s/\$(MARKETING_VERSION)/$VERSION/" -e 's/$(CURRENT_PROJECT_VERSION)/1/' \
    PalmaVeda-macOS/Resources/Info.plist > "$APP/Contents/Info.plist"
plutil -lint "$APP/Contents/Info.plist" >/dev/null

codesign --force --options runtime ${SIGN_IDENTITY:+--timestamp} --entitlements PalmaVeda-macOS/Resources/PalmaVedaHost.entitlements \
  --sign "${SIGN_IDENTITY:--}" "$APP"
codesign --verify --strict "$APP"

hdiutil create -quiet -volname PalmaVeda -srcfolder "$APP" -ov -format UDZO dist/PalmaVeda.dmg
echo "Built $APP and dist/PalmaVeda.dmg"
