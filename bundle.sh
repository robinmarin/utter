#!/bin/sh
# Build Utter.app. Ad-hoc signed, so macOS drops the Accessibility grant on every rebuild.
set -e
cd "$(dirname "$0")"
swift build -c release --build-system native
rm -rf Utter.app
mkdir -p Utter.app/Contents/MacOS
cp .build/release/utter Utter.app/Contents/MacOS/
cp Info.plist Utter.app/Contents/
codesign --force --sign - Utter.app
echo "Built Utter.app. Run: open Utter.app"
