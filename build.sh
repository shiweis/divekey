#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
dest="${1:-$PWD/build}"
cache="${SWIFT_MODULECACHE_PATH:-$PWD/build/ModuleCache}"
mode="${DIVEKEY_SIGNING_MODE:-local}"
signing=(--timestamp=none)
case "$mode" in
    local) ;;
    dry-run) SIGN_IDENTITY=-; signing+=(--options runtime) ;;
    self-signed)
        # No Hardened Runtime here. Without a Team ID its library validation
        # would refuse to load Sparkle, and only notarization requires it.
        [[ -n "${SIGN_IDENTITY:-}" && "$SIGN_IDENTITY" != - && "$SIGN_IDENTITY" != "Developer ID Application: "* ]] || {
            echo "Set SIGN_IDENTITY to the name of your self-signed code signing certificate." >&2
            exit 1
        } ;;
    distribution)
        [[ "${SIGN_IDENTITY:-}" == "Developer ID Application: "?* ]] || {
            echo "Set SIGN_IDENTITY to the full Developer ID Application identity." >&2
            exit 1
        }
        signing=(--options runtime --timestamp) ;;
    *) echo "Unknown DIVEKEY_SIGNING_MODE" >&2; exit 1 ;;
esac
identity="${SIGN_IDENTITY:--}"
# Optional: look for the identity only in this keychain file.
if [[ -n "${SIGN_KEYCHAIN:-}" ]]; then signing+=(--keychain "$SIGN_KEYCHAIN"); fi
sparkle=$(scripts/fetch-sparkle.sh)
mkdir -p "$dest" "$cache"
# -g writes a dSYM beside the linked binary.
flags=(-swift-version 5 -module-cache-path "$cache" -target "$(uname -m)-apple-macosx26.0" -O -g
       -F "$sparkle" -Xlinker -rpath -Xlinker @executable_path/../Frameworks)
if [[ "$mode" != local ]]; then
    # Release dSYMs are for reading crash reports. Keep the checkout, Sparkle
    # and module cache paths of this Mac out of them.
    flags+=(-debug-prefix-map "$PWD=." -file-compilation-dir .
            -Xfrontend -no-serialize-debugging-options -Xfrontend -no-clang-module-breadcrumbs)
fi
app="$dest/DiveKey.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$app/Contents/Frameworks"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/DiveKey.iconset"
swiftc -module-cache-path "$cache" Sources/DiveKeyIcon.swift Tools/BuildIcon.swift -o "$work/draw"
"$work/draw" "$work/DiveKey.iconset"
iconutil --convert icns "$work/DiveKey.iconset" --output "$app/Contents/Resources/DiveKey.icns"
cp Info.plist "$app/Contents/Info.plist"
if [[ "$mode" != local ]]; then
    for notice in LICENSE NOTICE; do
        if [[ -f "$notice" ]]; then cp "$notice" "$app/Contents/Resources/"; fi
    done
fi
cp "$sparkle/LICENSE" "$app/Contents/Resources/Sparkle-LICENSE.txt"

# Embed Sparkle. DiveKey isn't sandboxed, so it needs neither Sparkle's XPC
# services nor its headers and module map at run time.
framework="$app/Contents/Frameworks/Sparkle.framework"
rm -rf "$framework"
ditto "$sparkle/Sparkle.framework" "$framework"
for extra in XPCServices Headers PrivateHeaders Modules; do
    rm -rf "${framework:?}/$extra" "${framework:?}/Versions/B/$extra"
done

swiftc "${flags[@]}" Sources/*.swift -o "$work/DiveKey"
rm -rf "$dest/DiveKey.app.dSYM"
mv "$work/DiveKey.dSYM" "$dest/DiveKey.app.dSYM"
strip -S "$work/DiveKey" # The dSYM keeps the debug map. The UUIDs still match.
cp "$work/DiveKey" "$app/Contents/MacOS/DiveKey"

# Sign from the inside out with one identity, as Sparkle's documentation describes.
sign() { codesign --force --sign "$identity" "${signing[@]}" "$@"; }
sign "$framework/Versions/B/Autoupdate"
sign "$framework/Versions/B/Updater.app"
sign "$framework"
sign --identifier app.divekey.DiveKey "$app"
codesign --verify --deep --strict "$app"
echo "Built $app"
echo "Debug symbols in $dest/DiveKey.app.dSYM"
