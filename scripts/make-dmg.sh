#!/bin/bash
# Makes the DMG: a window with the app, an arrow and Applications.
#   scripts/make-dmg.sh build/Trackside.app build/Trackside.dmg
# Resources/dmg/DS_Store holds the window's layout. It only works for a volume called Trackside.
set -euo pipefail
cd "$(dirname "$0")/.."

app="$1" dmg="$2" folder="$(mktemp -d)"
trap 'rm -rf "$folder"' EXIT

ditto "$app" "$folder/Trackside.app"
ln -s /Applications "$folder/Applications"
mkdir "$folder/.background"
cp Resources/dmg/background.tiff "$folder/.background/background.tiff"
cp Resources/dmg/DS_Store "$folder/.DS_Store"

rm -f "$dmg"
hdiutil create -quiet -volname Trackside -srcfolder "$folder" -fs HFS+ -format ULFO "$dmg"
echo "Made $dmg"
