#!/bin/zsh
# Builds Daydream from the Xcode project and puts the signed app at build/Daydream.app.
# Usage: Scripts/bundle.sh [--run]
set -euo pipefail
cd "$(dirname "$0")/.."

xcodebuild -project Daydream.xcodeproj -scheme Daydream -configuration Release \
    -derivedDataPath .build/xcode -quiet build

APP="build/Daydream.app"
rm -rf "$APP"
mkdir -p build
# ditto keeps the code signature intact.
ditto .build/xcode/Build/Products/Release/Daydream.app "$APP"

echo "Built $APP"
if [[ "${1:-}" == "--run" ]]; then
    # If a call is running, Daydream picks it up again when it relaunches.
    # Only the app itself: the same program also runs as `Daydream mcp`, the go-between assistants
    # start, and those must stay up so the assistants keep their connection across a rebuild.
    APP_PROCESS='Daydream\.app/Contents/MacOS/Daydream$'
    pkill -f "$APP_PROCESS" 2>/dev/null || true
    while pgrep -f "$APP_PROCESS" >/dev/null; do sleep 0.1; done
    # LaunchServices can still think the old instance is alive for a moment: retry until it is up.
    for attempt in 1 2 3 4 5 6 7 8; do
        open "$APP" 2>/dev/null || true
        sleep 1
        pgrep -f "$APP_PROCESS" >/dev/null && break
    done
fi
