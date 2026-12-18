#!/bin/bash
# Download the pinned Sparkle release once, check its SHA-256 and print the
# folder that holds Sparkle.framework and Sparkle's bin/ tools.
set -euo pipefail
cd "$(dirname "$0")/.."

version=2.11.0
sha256=34940e60a4f8a0b1c3bcbb8a6ecc15a0708b55d0b667e9a3bfc732df354bb89e
url="https://github.com/sparkle-project/Sparkle/releases/download/$version/Sparkle-$version.tar.xz"
dest="${SPARKLE_DIR:-$PWD/build/Sparkle-$version}"

if [[ ! -f "$dest/.verified-$sha256" ]]; then
    echo "Downloading Sparkle $version" >&2
    mkdir -p "$(dirname "$dest")"
    work=$(mktemp -d "$(dirname "$dest")/sparkle.XXXXXX")
    trap 'rm -rf "$work"' EXIT
    curl --fail --silent --show-error --location --proto '=https' --retry 3 \
        --output "$work/Sparkle.tar.xz" "$url"
    echo "$sha256  $work/Sparkle.tar.xz" | shasum -a 256 -c - >&2
    mkdir "$work/unpacked"
    tar -xJf "$work/Sparkle.tar.xz" -C "$work/unpacked"
    [[ -d "$work/unpacked/Sparkle.framework" && -x "$work/unpacked/bin/sign_update" ]] || {
        echo "Unexpected Sparkle archive layout." >&2
        exit 1
    }
    touch "$work/unpacked/.verified-$sha256"
    rm -rf "$dest"
    mv "$work/unpacked" "$dest"
fi
echo "$dest"
