#!/bin/bash
# Build a local rehearsal or explicitly submit one Developer ID build to Apple.
set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "$*" >&2; exit 1; }
usage="Usage: $0 --dry-run | --notarize"
[[ $# == 1 ]] || fail "$usage"
case "$1" in
    --dry-run)
        mode=dry-run
        root="$PWD/build/distribution-smoke"
        suffix=-dry-run ;;
    --notarize)
        [[ -n "${NOTARY_PROFILE:-}" ]] || fail "Set NOTARY_PROFILE to a notarytool Keychain profile."
        [[ "${SIGN_IDENTITY:-}" == "Developer ID Application: "?* ]] ||
            fail "Set SIGN_IDENTITY to the full Developer ID Application identity."
        mode=distribution
        root="$PWD/build/distribution"
        suffix= ;;
    --help|-h) echo "$usage"; exit 0 ;;
    *) fail "$usage" ;;
esac
[[ "$(uname -m)" == arm64 ]] || fail "Run natively on Apple silicon."
version=$(plutil -extract CFBundleShortVersionString raw -o - Info.plist)
build=$(plutil -extract CFBundleVersion raw -o - Info.plist)
[[ "$version" =~ ^[0-9]+[.][0-9]+[.][0-9]+$ && "$build" =~ ^[0-9]+$ ]] ||
    fail "Expected a three-part version and integer build number in Info.plist."
name="DiveKey-$version-$build-arm64$suffix"
archive="$name.zip"
mkdir -p "$root"
out=$(mktemp -d "$root/$name.XXXXXX")
work="$out/staging"
mkdir "$work"
trap 'rm -rf "$work"' EXIT
export SWIFT_MODULECACHE_PATH="$root/ModuleCache"

verify_app() {
    local bundle="$1" details
    [[ "$(lipo -archs "$bundle/Contents/MacOS/DiveKey")" == arm64 ]] ||
        fail "Expected an arm64 executable."
    codesign --verify --deep --strict "$bundle"
    details=$(codesign --display --verbose=4 "$bundle" 2>&1)
    grep -q '^Identifier=app\.divekey\.DiveKey$' <<< "$details" || fail "Unexpected identifier."
    grep -q '^CodeDirectory .*flags=.*runtime' <<< "$details" || fail "Missing Hardened Runtime."
    if [[ "$mode" == distribution ]]; then
        grep -Fxq "Authority=$SIGN_IDENTITY" <<< "$details" || fail "Unexpected signing identity."
        grep -q '^Timestamp=.' <<< "$details" || fail "Missing secure timestamp."
    else
        grep -q '^Signature=adhoc$' <<< "$details" || fail "Expected ad hoc signing."
    fi
}

./test.sh
DIVEKEY_SIGNING_MODE="$mode" ./build.sh "$work"
app="$work/DiveKey.app"
verify_app "$app"
if [[ "$mode" == distribution ]]; then
    ditto -c -k --keepParent "$app" "$work/submission.zip"
    receipt="$out/notarization.json"
    echo "Submitting to Apple. Notarization result will be saved in $receipt"
    xcrun notarytool submit "$work/submission.zip" --keychain-profile "$NOTARY_PROFILE" \
        --wait --output-format json > "$receipt"
    [[ "$(plutil -extract status raw -o - "$receipt")" == Accepted ]] ||
        fail "Apple did not accept this submission. Inspect $receipt."
    xcrun stapler staple "$app"
fi

# A ZIP cannot carry the ticket itself. Repackage and inspect the extracted app.
ditto -c -k --keepParent "$app" "$work/$archive"
ditto -x -k "$work/$archive" "$work/unpacked"
restored="$work/unpacked/DiveKey.app"
verify_app "$restored"
if [[ "$mode" == distribution ]]; then
    xcrun stapler validate "$restored"
    spctl --assess --type execute --verbose=4 "$restored"
else
    echo "Local rehearsal only. No notarization or Gatekeeper checks. Do not distribute."
fi
(
    cd "$work"
    shasum -a 256 "$archive" > "$archive.sha256"
    shasum -a 256 -c "$archive.sha256"
    mv "$archive" "$archive.sha256" "$out/"
)
echo "Verified ZIP and checksum in $out"
