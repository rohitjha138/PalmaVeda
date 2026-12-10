#!/bin/sh
# Builds an unsigned dist/PalmaVeda.ipa for AltStore / SideStore, which re-sign it with your free Apple ID.
# Needs full Xcode and XcodeGen (brew install xcodegen).
set -eu
cd "$(dirname "$0")/.."
xcodegen generate
xcodebuild -project PalmaVeda.xcodeproj -scheme PalmaVeda -configuration Release \
  -destination 'generic/platform=iOS' -archivePath build/PalmaVeda.xcarchive \
  CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY="" archive
rm -rf build/Payload && mkdir -p build/Payload dist
cp -R build/PalmaVeda.xcarchive/Products/Applications/PalmaVeda.app build/Payload/
(cd build && zip -qry ../dist/PalmaVeda.ipa Payload)
echo "Built dist/PalmaVeda.ipa"
