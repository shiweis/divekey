#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
cache="${SWIFT_MODULECACHE_PATH:-$PWD/build/ModuleCache}"
mkdir -p build "$cache"
swiftc -swift-version 5 -module-cache-path "$cache" -target "$(uname -m)-apple-macosx26.0" -O \
    Tools/StemProbe/*.swift -o build/stem-probe
echo "Built build/stem-probe"
