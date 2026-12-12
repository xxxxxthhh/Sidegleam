#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
bin=$(swift build -c release --show-bin-path)
mkdir -p build
app=build/Sidegleam.app
mkdir -p "$app/Contents/Resources" "$app/Contents/MacOS" build/Sidegleam.iconset
swift scripts/icon.swift build/Sidegleam.iconset
iconutil -c icns build/Sidegleam.iconset -o "$app/Contents/Resources/Sidegleam.icns"
cp Resources/Info.plist "$app/Contents/Info.plist"
install -m 755 "$bin/Sidegleam" "$app/Contents/MacOS/Sidegleam"
plutil -lint "$app/Contents/Info.plist"
codesign --force --sign - "$app"
codesign --verify --strict --verbose "$app"
echo "Built $app"
