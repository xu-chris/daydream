#!/bin/zsh
# Builds Daydream and packs it as the disk image people download: open it, and there is
# Daydream on a sheet of squared paper, an arrow, and Applications to drag it onto.
#
# Usage: Scripts/dmg.sh [--plain] [--app PATH] [--output PATH]
#   (nothing)       builds the app and lays the window out          → build/Daydream.dmg
#   --plain         doesn't ask Finder; uses the layout saved earlier, if there is one
#   --app PATH      packs this app instead of building one (a signed, notarized build from CI)
#   --output PATH   where to write the image
#
# Laying out the window (backdrop, icon places, size) is done by asking Finder, the only way
# macOS offers. The first run asks once for permission to control Finder; run it from your
# own terminal. What Finder wrote is then saved as Config/dmg-layout.DS_Store, and --plain
# reuses it — that is how a machine without a Finder to ask (CI) produces the same window.
#
# An app built here is signed the way Scripts/bundle.sh signs it. For a download from a website
# it must be signed with a Developer ID certificate and notarized, or macOS refuses to open it.
set -euo pipefail
cd "$(dirname "$0")/.."

NAME="Daydream"
IMAGE="build/$NAME.dmg"
VOLUME="/Volumes/$NAME"
LAYOUT="Config/dmg-layout.DS_Store"
PLAIN=false
APP=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --plain) PLAIN=true ;;
        --app) APP="$2"; shift ;;
        --output) IMAGE="$2"; shift ;;
        *) echo "Unknown option: $1" >&2; exit 2 ;;
    esac
    shift
done

# Finder finds the volume by its name, so only one may be open while it lays the window out.
if ! $PLAIN && [[ -d "$VOLUME" ]]; then
    echo "A volume named $NAME is already open ($VOLUME). Eject it first." >&2
    exit 1
fi

if [[ -z "$APP" ]]; then
    Scripts/bundle.sh
    APP="build/$NAME.app"
fi

WORK="$(mktemp -d)"
STAGING="$WORK/$NAME"
DRAFT="$WORK/draft.dmg"
trap 'hdiutil detach "$VOLUME" -quiet 2>/dev/null || true; rm -rf "$WORK"' EXIT

mkdir -p "$STAGING/.background"
# ditto keeps the code signature intact.
ditto "$APP" "$STAGING/$NAME.app"
ln -s /Applications "$STAGING/Applications"
cp Config/dmg-background.tiff "$STAGING/.background/background.tiff"
cp "$APP/Contents/Resources/AppIcon.icns" "$STAGING/.VolumeIcon.icns"

# A writable draft first: the volume's icon and its window layout are written onto the volume itself.
hdiutil create -volname "$NAME" -srcfolder "$STAGING" -fs HFS+ -format UDRW -quiet "$DRAFT"
if $PLAIN; then
    # Nobody needs to see it: mounted out of the way, whatever else is open.
    VOLUME="$WORK/volume"
    hdiutil attach "$DRAFT" -readwrite -noverify -noautoopen -nobrowse -mountpoint "$VOLUME" -quiet
else
    hdiutil attach "$DRAFT" -readwrite -noverify -noautoopen -quiet
fi

# The volume shows the app's icon instead of a plain drive.
SetFile -a C "$VOLUME"

if ! $PLAIN; then
    # Places are measured from the window's top left, to the middle of each icon; the backdrop
    # (660 × 400) has its arrow between them.
    osascript <<APPLESCRIPT
tell application "Finder"
    tell disk "$NAME"
        open
        set current view of container window to icon view
        set toolbar visible of container window to false
        set statusbar visible of container window to false
        set pathbar visible of container window to false
        set sidebar width of container window to 0
        set layout to the icon view options of container window
        set arrangement of layout to not arranged
        set icon size of layout to 104
        set text size of layout to 13
        set background picture of layout to file ".background:background.tiff"
        set position of item "$NAME.app" of container window to {180, 170}
        set position of item "Applications" of container window to {480, 170}
        -- What only shows for people who have Finder show hidden files goes below the fold.
        set position of item ".background" of container window to {180, 560}
        set position of item ".VolumeIcon.icns" of container window to {480, 560}
        -- The size last, and once more after Finder has settled: set while the toolbar is
        -- still going away, the window keeps the toolbar's minimum width.
        delay 1
        set the bounds of container window to {240, 160, 900, 588}
        update without registering applications
        delay 1
        close
        open
        delay 1
        set the bounds of container window to {240, 160, 900, 588}
        update without registering applications
        delay 1
        set result to the bounds of container window
        close
        return result
    end tell
end tell
APPLESCRIPT
    # Finder writes the layout a moment after it is told; then keep it for --plain.
    sync
    for wait in 1 2 3 4 5; do [[ -s "$VOLUME/.DS_Store" ]] && break; sleep 1; done
    [[ -s "$VOLUME/.DS_Store" ]] && cp "$VOLUME/.DS_Store" "$LAYOUT"
elif [[ -f "$LAYOUT" ]]; then
    cp "$LAYOUT" "$VOLUME/.DS_Store"
fi

# Finder's own bookkeeping doesn't belong in a download.
rm -rf "$VOLUME/.fseventsd" "$VOLUME/.Trashes"

sync
hdiutil detach "$VOLUME" -quiet
mkdir -p "$(dirname "$IMAGE")"
rm -f "$IMAGE"
hdiutil convert "$DRAFT" -format UDZO -imagekey zlib-level=9 -quiet -o "$IMAGE"

echo "Built $IMAGE ($(du -h "$IMAGE" | cut -f1 | tr -d ' '))$($PLAIN && echo ', without the window layout')"
