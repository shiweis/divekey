#!/bin/bash
# Build a local rehearsal, a release signed with your self-signed certificate,
# or explicitly submit one Developer ID build to Apple.
set -euo pipefail
cd "$(dirname "$0")/.."

fail() { echo "$*" >&2; exit 1; }
usage="Usage: $0 --dry-run | --unsigned | --notarize"
[[ $# == 1 ]] || fail "$usage"
case "$1" in
    --dry-run)
        mode=dry-run
        root="$PWD/build/distribution-smoke"
        suffix=-dry-run ;;
    --unsigned)
        # Not notarized. Signed with the certificate from setup-release-signing.sh,
        # so Accessibility and Sparkle recognize each new release as the same app.
        SIGN_IDENTITY="${SIGN_IDENTITY:-DiveKey Self-Signed}"
        [[ "$SIGN_IDENTITY" != - && "$SIGN_IDENTITY" != "Developer ID Application: "* ]] ||
            fail "--unsigned needs your self-signed certificate. Use --notarize for Developer ID."
        export SIGN_IDENTITY
        mode=self-signed
        root="$PWD/build/release"
        suffix= ;;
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
if [[ "$mode" != dry-run ]] && ! plutil -extract SUPublicEDKey raw -o - Info.plist >/dev/null 2>&1; then
    fail "Info.plist has no SUPublicEDKey, so this release could never update. Run scripts/setup-release-signing.sh."
fi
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
    case "$mode" in
        distribution)
            grep -q '^CodeDirectory .*flags=.*runtime' <<< "$details" || fail "Missing Hardened Runtime."
            grep -Fxq "Authority=$SIGN_IDENTITY" <<< "$details" || fail "Unexpected signing identity."
            grep -q '^Timestamp=.' <<< "$details" || fail "Missing secure timestamp." ;;
        self-signed)
            # Library validation would refuse Sparkle without a Team ID.
            ! grep -q '^CodeDirectory .*flags=.*runtime' <<< "$details" || fail "Unexpected Hardened Runtime."
            grep -Fxq "Authority=$SIGN_IDENTITY" <<< "$details" || fail "Unexpected signing identity."
            # Pinning the certificate keeps the Accessibility grant across updates.
            codesign --display --requirements - "$bundle" 2>&1 | grep -q 'certificate leaf = H"' ||
                fail "The designated requirement doesn't pin the certificate." ;;
        *)
            grep -q '^CodeDirectory .*flags=.*runtime' <<< "$details" || fail "Missing Hardened Runtime."
            grep -q '^Signature=adhoc$' <<< "$details" || fail "Expected ad hoc signing." ;;
    esac
    # Sparkle and its helpers must carry the app's signature.
    local signer framework="$bundle/Contents/Frameworks/Sparkle.framework"
    signer=$(grep -E '^(Authority|Signature|TeamIdentifier)=' <<< "$details")
    for part in "$framework" "$framework/Versions/B/Autoupdate" "$framework/Versions/B/Updater.app"; do
        [[ "$(codesign --display --verbose=4 "$part" 2>&1 | grep -E '^(Authority|Signature|TeamIdentifier)=')" == "$signer" ]] ||
            fail "$(basename "$part") isn't signed like the app."
    done
    [[ ! -e "$framework/XPCServices" && ! -e "$framework/Versions/B/XPCServices" ]] ||
        fail "Sparkle's XPC services should not be embedded."
}

./test.sh
DIVEKEY_SIGNING_MODE="$mode" ./build.sh "$work"
app="$work/DiveKey.app"
verify_app "$app"
[[ "$(dwarfdump --uuid "$app/Contents/MacOS/DiveKey" | awk '{print $2}')" == \
   "$(dwarfdump --uuid "$work/DiveKey.app.dSYM" | awk '{print $2}')" ]] || fail "The dSYM doesn't match the app."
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
case "$mode" in
    distribution)
        xcrun stapler validate "$restored"
        spctl --assess --type execute --verbose=4 "$restored" ;;
    self-signed)
        echo "Not notarized. Gatekeeper blocks the first launch until the user chooses Open Anyway." ;;
    *)
        echo "Local rehearsal only. No notarization or Gatekeeper checks. Do not distribute." ;;
esac
(
    cd "$work"
    shasum -a 256 "$archive" > "$archive.sha256"
    shasum -a 256 -c "$archive.sha256"
    mv "$archive" "$archive.sha256" "$out/"
    # Keep debug symbols for reading crash reports from this exact build.
    ditto -c -k --keepParent DiveKey.app.dSYM "$out/$name.dSYM.zip"
)
if [[ "$mode" != dry-run ]]; then
    scripts/appcast.sh "$out/$archive" "$out"
fi
echo "Verified ZIP and checksum in $out"
