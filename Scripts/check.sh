#!/bin/zsh
# What CI runs, and what to run before pushing: the package's tests, then a build of the app.
# The build is unsigned, so it needs no certificate or team; Scripts/bundle.sh makes the signed app.
set -euo pipefail
cd "$(dirname "$0")/.."

echo "== Release planner"
Scripts/release-plan.py --self-test

echo "== Tests (DaydreamCore)"
swift test --package-path Packages/DaydreamCore

echo "== Build (Daydream.app, unsigned)"
xcodebuild -project Daydream.xcodeproj -scheme Daydream -configuration Release \
    -derivedDataPath .build/ci -quiet build \
    CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=""

echo "== Passed"
