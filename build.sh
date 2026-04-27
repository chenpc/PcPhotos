#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

CONFIG="${CONFIG:-Debug}"

if [[ ! -d PcPhotos.xcodeproj ]]; then
    echo "==> Generating Xcode project (xcodegen)"
    xcodegen generate
fi

echo "==> Building PcPhotos ($CONFIG)"
if command -v xcbeautify >/dev/null 2>&1; then
    set -o pipefail
    xcodebuild \
        -project PcPhotos.xcodeproj \
        -scheme PcPhotos \
        -configuration "$CONFIG" \
        -destination 'platform=macOS' \
        -derivedDataPath build \
        build | xcbeautify
else
    xcodebuild \
        -project PcPhotos.xcodeproj \
        -scheme PcPhotos \
        -configuration "$CONFIG" \
        -destination 'platform=macOS' \
        -derivedDataPath build \
        build
fi

echo "==> Build done: build/Build/Products/$CONFIG/PcPhotos.app"
