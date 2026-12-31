#!/bin/bash
# Builds build/Trackside.app. Pass --install to also copy it to /Applications.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
binary="$(swift build -c release --show-bin-path)/Trackside"
app=build/Trackside.app
iconset=build/Trackside.iconset

rm -rf "$app" "$iconset"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$iconset"
cp "$binary" "$app/Contents/MacOS/Trackside"
cp Resources/Info.plist "$app/Contents/Info.plist"
"$binary" --export-icon "$iconset"
iconutil -c icns "$iconset" -o "$app/Contents/Resources/Trackside.icns"
rm -rf "$iconset"
codesign --force --sign - "$app"
echo "Built $app"

if [[ "${1:-}" == "--install" ]]; then
    ditto "$app" /Applications/Trackside.app
    echo "Installed /Applications/Trackside.app"
fi
