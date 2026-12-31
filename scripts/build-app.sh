#!/bin/bash
# Builds build/Trackside.app. Pass --install to also copy it to /Applications.
set -euo pipefail
cd "$(dirname "$0")/.."
source scripts/lib.sh

bundle_app
# Without the address of the update list, the app has no updater. An update would replace your own build.
plutil -remove SUFeedURL "$app/Contents/Info.plist"
sign_app -
echo "Built $app"

if [[ "${1:-}" == "--install" ]]; then
    rm -rf /Applications/Trackside.app
    ditto "$app" /Applications/Trackside.app
    echo "Installed /Applications/Trackside.app"
fi
