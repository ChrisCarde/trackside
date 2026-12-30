#!/bin/bash
# Builds build/Runner.app. Pass --install to also copy it to /Applications.
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
binary="$(swift build -c release --show-bin-path)/RunnerApp"
app=build/Runner.app
iconset=build/Runner.iconset

rm -rf "$app" "$iconset"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$iconset"
cp "$binary" "$app/Contents/MacOS/Runner"
cp Resources/Info.plist "$app/Contents/Info.plist"
"$binary" --export-icon "$iconset"
iconutil -c icns "$iconset" -o "$app/Contents/Resources/Runner.icns"
rm -rf "$iconset"
codesign --force --sign - "$app"
echo "Built $app"

if [[ "${1:-}" == "--install" ]]; then
    ditto "$app" /Applications/Runner.app
    echo "Installed /Applications/Runner.app"
fi
