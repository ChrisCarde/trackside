# shellcheck shell=bash disable=SC2034
# Shared by build-app.sh and release.sh, which run it from the top of the repository.

app=build/Trackside.app
# Where Swift builds. A release starts with an empty one.
scratch="${scratch:-.build}"
sparkle="$scratch/artifacts/sparkle/Sparkle/bin"

plist_get() { plutil -extract "$1" raw -o - "$2"; }

# Puts together build/Trackside.app, not signed yet.
bundle_app() {
    swift build --scratch-path "$scratch" -c release --product Trackside
    local products contents="$app/Contents" iconset=build/Trackside.iconset
    products="$(swift build --scratch-path "$scratch" -c release --show-bin-path)"

    rm -rf "$app" "$iconset"
    mkdir -p "$contents/MacOS" "$contents/Resources" "$contents/Frameworks" "$iconset"
    cp "$products/Trackside" "$contents/MacOS/Trackside"
    # The debug symbols name the folders of the Mac it was built on.
    strip -S "$contents/MacOS/Trackside"
    cp Resources/Info.plist "$contents/Info.plist"

    "$products/Trackside" --export-icon "$iconset"
    iconutil -c icns "$iconset" -o "$contents/Resources/Trackside.icns"
    rm -rf "$iconset"

    # Only sandboxed apps need Sparkle's XPC services.
    ditto "$products/Sparkle.framework" "$contents/Frameworks/Sparkle.framework"
    rm -rf "$contents/Frameworks/Sparkle.framework/XPCServices" \
        "$contents/Frameworks/Sparkle.framework/Versions/B/XPCServices"
}

# sign_app <identity> [codesign options]: from the inside out, as Sparkle's documentation asks.
sign_app() {
    local identity="$1" framework="$app/Contents/Frameworks/Sparkle.framework"
    shift
    codesign --force --sign "$identity" "$@" "$framework/Versions/B/Autoupdate"
    codesign --force --sign "$identity" "$@" "$framework/Versions/B/Updater.app"
    codesign --force --sign "$identity" "$@" "$framework"
    codesign --force --sign "$identity" "$@" --entitlements Resources/Trackside.entitlements "$app"
    codesign --verify --strict --deep "$app"
}
