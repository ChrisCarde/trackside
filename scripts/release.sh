#!/bin/bash
# Builds, signs and notarizes a release, and leaves it on GitHub as a draft. See docs/RELEASING.md.
#   scripts/release.sh 0.2.0
#   scripts/release.sh 0.2.0 --dry-run   changes nothing in git or on GitHub
set -euo pipefail
cd "$(dirname "$0")/.."
scratch=build/scratch
source scripts/lib.sh

version="${1:-}" dry_run="${2:-}"
tag="v$version" info=Resources/Info.plist notary_profile=trackside
out="build/release" dmg="build/release/Trackside.dmg"

fail() { echo "error: $*" >&2; exit 1; }
step() { printf '\n==> %s\n' "$*"; }

[[ "$version" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || fail "usage: scripts/release.sh 1.2.3 [--dry-run]"
[[ -z "$dry_run" || "$dry_run" == "--dry-run" ]] || fail "unknown option $dry_run"

step "Checking"
notes="$(awk -v heading="## $version" '$0 == heading { on = 1; next } /^## / { on = 0 } on' CHANGELOG.md)"
[[ -n "${notes//[[:space:]]/}" ]] || fail "CHANGELOG.md has no section \"## $version\""
[[ -z "$(git status --porcelain)" ]] || fail "there are uncommitted changes"
[[ -z "$(git tag --list "$tag")" ]] || fail "$tag exists already"

old_version="$(plist_get CFBundleShortVersionString "$info")"
newest="$(printf '%s\n' "$old_version" "$version" | sort -t. -k1,1n -k2,2n -k3,3n | tail -1)"
[[ "$newest" == "$version" ]] || fail "$version is older than $old_version"

if [[ -z "$dry_run" ]]; then
    [[ "$(git branch --show-current)" == main ]] || fail "not on main"
    git fetch --quiet --tags origin main
    [[ "$(git rev-parse HEAD)" == "$(git rev-parse origin/main)" ]] || fail "main and origin/main differ"
    [[ -z "$(git tag --list "$tag")" ]] || fail "$tag exists on GitHub already"
    ci="$(gh run list --workflow ci.yml --commit "$(git rev-parse HEAD)" --limit 1 --json conclusion --jq '.[0].conclusion')"
    [[ "$ci" == success ]] || fail "CI hasn't passed for this commit (${ci:-no run})"
fi

# Lists valid certificates only, so an expired one ends here.
identities="$(security find-identity -v -p codesigning | grep "${SIGN_IDENTITY:-Developer ID Application}" | awk '{ print $2 }' || true)"
[[ -n "$identities" ]] || fail "no valid Developer ID Application certificate"
[[ "$(wc -l <<<"$identities")" -eq 1 ]] || fail "several certificates match; set SIGN_IDENTITY to the fingerprint of one"
xcrun notarytool history --keychain-profile "$notary_profile" >/dev/null 2>&1 ||
    fail "notarization isn't set up; see docs/RELEASING.md"
# macOS asks for this one each time, so that no other program can use it unnoticed.
echo "macOS asks for the update key now. Choose Allow, not Always Allow."
update_key="$(security find-generic-password -a trackside -s "Trackside update key" -w)" || fail "no update key; see docs/RELEASING.md"
[[ "$(printf '%s\n' "$update_key" | swift scripts/public-key.swift)" == "$(plist_get SUPublicEDKey "$info")" ]] ||
    fail "the update key in the keychain doesn't match SUPublicEDKey in $info"

# Until everything is built, a failure puts the version back.
trap 'git checkout --quiet -- "$info"' EXIT
if [[ "$version" != "$old_version" ]]; then
    plutil -replace CFBundleShortVersionString -string "$version" "$info"
    plutil -replace CFBundleVersion -string "$(($(plist_get CFBundleVersion "$info") + 1))" "$info"
fi

# `notarytool` succeeds even when Apple says no, so the answer is read.
notarize() {
    local result id
    result="$(xcrun notarytool submit "$1" --keychain-profile "$notary_profile" --wait --output-format json)"
    id="$(plutil -extract id raw -o - - <<<"$result")"
    [[ "$(plutil -extract status raw -o - - <<<"$result")" == Accepted ]] || {
        xcrun notarytool log "$id" --keychain-profile "$notary_profile" >&2
        fail "Apple didn't accept $1"
    }
}

# Nothing left over from other builds goes into a release.
rm -rf "$scratch"

step "Testing"
swift test --scratch-path "$scratch" --quiet

step "Building and signing $version"
rm -rf "$out"
mkdir -p "$out"
bundle_app
sign_app "$identities" --options runtime --timestamp
if grep -rqF "$HOME/" "$app"; then fail "the app contains paths of this Mac"; fi

step "Notarizing the app"
ditto -c -k --keepParent "$app" build/notarize.zip
notarize build/notarize.zip
rm build/notarize.zip
xcrun stapler staple --quiet "$app"

step "Making and notarizing the DMG"
scripts/make-dmg.sh "$app" "$dmg"
codesign --force --sign "$identities" --timestamp "$dmg"
notarize "$dmg"
xcrun stapler staple --quiet "$dmg"
spctl --assess --type execute "$app"
spctl --assess --type open --context context:primary-signature "$dmg"

step "Making the update list"
printf '%s\n' "$notes" >"$out/Trackside.md"
"$sparkle/generate_appcast" --ed-key-file - --embed-release-notes --maximum-deltas 0 \
    --download-url-prefix "https://github.com/ChrisCarde/trackside/releases/download/$tag/" \
    --link "https://github.com/ChrisCarde/trackside" "$out" < <(printf '%s\n' "$update_key")
grep -q "<sparkle:shortVersionString>$version<" "$out/appcast.xml" || fail "the update list lacks $version"
grep -q 'sparkle:edSignature="' "$out/appcast.xml" || fail "the update isn't signed"

if [[ -n "$dry_run" ]]; then
    step "Dry run: everything is in $out, and nothing was committed or uploaded"
    exit 0
fi

step "Tagging and uploading"
git diff --quiet -- "$info" || git commit --quiet -m "Release $version" -- "$info"
trap - EXIT
git tag -a "$tag" -m "Trackside $version"
git push --quiet --atomic origin main "$tag" ||
    fail "$tag exists only on this Mac. Undo it with: git tag -d $tag && git reset --hard origin/main"
gh release create "$tag" --draft --verify-tag --title "Trackside $version" --notes "$notes" "$dmg" "$out/appcast.xml" ||
    fail "$tag is on GitHub without its files. Create a draft release for it there, and add $dmg and $out/appcast.xml"
echo "Try the DMG from the draft, then press Publish. That also offers the update to everyone."
