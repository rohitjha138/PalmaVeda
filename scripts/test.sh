#!/bin/sh
# Runs SharedKit tests. With only the Command Line Tools, swift-testing needs its framework paths spelled out.
set -eu
cd "$(dirname "$0")/../SharedKit"
DEV=$(xcode-select -p)
case "$DEV" in
  */CommandLineTools)
    F="$DEV/Library/Developer/Frameworks"; L="$DEV/Library/Developer/usr/lib"
    swift test -Xswiftc -F"$F" -Xlinker -F"$F" -Xlinker -rpath -Xlinker "$F" -Xlinker -rpath -Xlinker "$L" ;;
  *) swift test ;;
esac
