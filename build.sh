#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
dest="${1:-$PWD/build}"
cache="${SWIFT_MODULECACHE_PATH:-$PWD/build/ModuleCache}"
signing=(--timestamp=none)
case "${DIVEKEY_SIGNING_MODE:-local}" in
    local) ;;
    dry-run) SIGN_IDENTITY=-; signing+=(--options runtime) ;;
    distribution)
        [[ "${SIGN_IDENTITY:-}" == "Developer ID Application: "?* ]] || {
            echo "Set SIGN_IDENTITY to the full Developer ID Application identity." >&2
            exit 1
        }
        signing=(--options runtime --timestamp) ;;
    *) echo "Unknown DIVEKEY_SIGNING_MODE" >&2; exit 1 ;;
esac
mkdir -p "$dest" "$cache"
flags=(-swift-version 5 -module-cache-path "$cache" -target "$(uname -m)-apple-macosx26.0" -O)
app="$dest/DiveKey.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
iconwork=$(mktemp -d)
trap 'rm -rf "$iconwork"' EXIT
mkdir "$iconwork/DiveKey.iconset"
swiftc -module-cache-path "$cache" Sources/DiveKeyIcon.swift Tools/BuildIcon.swift -o "$iconwork/draw"
"$iconwork/draw" "$iconwork/DiveKey.iconset"
iconutil --convert icns "$iconwork/DiveKey.iconset" --output "$app/Contents/Resources/DiveKey.icns"
cp Info.plist "$app/Contents/Info.plist"
if [[ "${DIVEKEY_SIGNING_MODE:-local}" != local ]]; then
    for notice in LICENSE NOTICE; do
        if [[ -f "$notice" ]]; then cp "$notice" "$app/Contents/Resources/"; fi
    done
fi
swiftc "${flags[@]}" Sources/*.swift -o "$app/Contents/MacOS/DiveKey"
codesign --force --sign "${SIGN_IDENTITY:--}" --identifier app.divekey.DiveKey "${signing[@]}" "$app"
codesign --verify --strict "$app"
echo "Built $app"
