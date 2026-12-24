#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# package.sh has already prepared the local SDK overlay via swift.sh.
overlay="$PWD/.build/toolchain-support/overlay.json"
if [ -f "$overlay" ]; then
    xcrun swift -vfsoverlay "$overlay" -Xcc -ivfsoverlay -Xcc "$overlay" scripts/render-assets.swift
else
    xcrun swift scripts/render-assets.swift
fi
