#!/bin/sh
# Build Utter.app, signed with the "Utter Local" certificate from make-cert.sh so
# permissions survive rebuilds. Without it, falls back to ad-hoc (permissions reset each build).
set -e
cd "$(dirname "$0")"
swift build -c release --build-system native
rm -rf Utter.app
mkdir -p Utter.app/Contents/MacOS
cp .build/release/utter Utter.app/Contents/MacOS/
cp Info.plist Utter.app/Contents/
id=-
security find-certificate -c "Utter Local" >/dev/null 2>&1 && id="Utter Local"
codesign --force --sign "$id" Utter.app
echo "Built Utter.app. Run: open Utter.app"
