#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

CONFIG="${CONFIG:-Debug}"
APP="build/Build/Products/$CONFIG/PcPhotos.app"

if [[ ! -d "$APP" ]]; then
    echo "==> $APP not found, building first"
    ./build.sh
fi

echo "==> Launching $APP"
open "$APP"
