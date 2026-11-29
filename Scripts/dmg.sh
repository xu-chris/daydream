#!/bin/zsh
# Builds Daydream and packs it as the disk image people download: open it, and there is
# Daydream next to a shortcut to Applications, to drag one onto the other.
# Usage: Scripts/dmg.sh        → build/Daydream.dmg
#
# The app inside is signed the way Scripts/bundle.sh signs it. For a download from a website it
# must be signed with a Developer ID certificate and notarized, or macOS refuses to open it.
set -euo pipefail
cd "$(dirname "$0")/.."

Scripts/bundle.sh

STAGING="$(mktemp -d)/Daydream"
IMAGE="build/Daydream.dmg"
mkdir -p "$STAGING"
trap 'rm -rf "$(dirname "$STAGING")"' EXIT

# ditto keeps the code signature intact.
ditto build/Daydream.app "$STAGING/Daydream.app"
ln -s /Applications "$STAGING/Applications"

rm -f "$IMAGE"
hdiutil create -volname "Daydream" -srcfolder "$STAGING" -fs HFS+ -format UDZO -imagekey zlib-level=9 -quiet "$IMAGE"

echo "Built $IMAGE ($(du -h "$IMAGE" | cut -f1 | tr -d ' '))"
