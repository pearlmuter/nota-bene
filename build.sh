#!/bin/bash
set -eu
cd "$(dirname "$0")"
export CLANG_MODULE_CACHE_PATH="$PWD/.build/cache"
app="$PWD/Nota Bene.app/Contents"
mkdir -p "$app/MacOS" "$app/Resources" .build/cache
cp Resources/Info.plist "$app/"
cp Resources/Bravura* Scripts/analyze.py Scripts/transcribe.py Scripts/import_score.py "$app/Resources/"
icons=.build/AppIcon.iconset
mkdir -p "$icons"
for size in 16 32 128 256 512; do
    sips -z "$size" "$size" Resources/Icon.png --out "$icons/icon_${size}x${size}.png" >/dev/null
    double=$((size*2))
    sips -z "$double" "$double" Resources/Icon.png --out "$icons/icon_${size}x${size}@2x.png" >/dev/null
done
iconutil -c icns "$icons" -o "$app/Resources/AppIcon.icns"
swiftc -swift-version 5 -target "$(uname -m)-apple-macos14.0" Sources/*.swift -o "$app/MacOS/NotaBene"
codesign --force --sign - "$app/.."
