#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

APP="SkyWallpaper.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

cp Info.plist "$APP/Contents/Info.plist"
cp sky.html "$APP/Contents/Resources/sky.html"
cp AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"

swiftc -O \
  -target arm64-apple-macos13.0 \
  -o "$APP/Contents/MacOS/SkyWallpaper" \
  main.swift \
  -framework AppKit \
  -framework WebKit \
  -framework CoreGraphics \
  -framework IOKit

# Ad-hoc sign executable first, then bundle (avoiding deprecated --deep)
codesign --force --sign - "$APP/Contents/MacOS/SkyWallpaper"
codesign --force --sign - "$APP"

echo "built $APP (v0.3)"
