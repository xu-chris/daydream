#!/bin/zsh
# Builds the app for a release and packs it as the disk image that is attached to it.
#
# Usage: Scripts/release-build.sh VERSION [BUILD_NUMBER]     → build/release/Daydream-VERSION.dmg
#
# How it is signed depends on what it is given:
#
#   • With a Developer ID certificate in the keychain and SIGNING_IDENTITY set (for example
#     "Developer ID Application: Jane Doe (TEAMID)"), the app is signed for download. If the
#     App Store Connect key is given as well (NOTARY_KEY_PATH, NOTARY_KEY_ID, NOTARY_ISSUER),
#     the image is notarized and stapled, and opens on any Mac without a warning.
#   • Without them the app is signed only for the machine that built it ("ad hoc"), and the
#     image is named …-unsigned.dmg: macOS will warn before opening it.
#
# Prints the image's path on its last line.
set -euo pipefail
cd "$(dirname "$0")/.."

VERSION="${1:?Usage: Scripts/release-build.sh VERSION [BUILD_NUMBER]}"
BUILD="${2:-1}"
OUT="build/release"
DERIVED=".build/release"
PROJECT="Daydream.xcodeproj/project.pbxproj"

# The version goes into the project for this build only (see ci_scripts/ci_pre_xcodebuild.sh,
# which does the same on Xcode Cloud); the file is put back afterwards.
cp "$PROJECT" "$PROJECT.before-release"
trap 'mv -f "$PROJECT.before-release" "$PROJECT"' EXIT
CI_PRIMARY_REPOSITORY_PATH="$PWD" CI_TAG="v$VERSION" CI_BUILD_NUMBER="$BUILD" ci_scripts/ci_pre_xcodebuild.sh

if [[ -n "${SIGNING_IDENTITY:-}" ]]; then
    TEAM="${SIGNING_IDENTITY##*\(}"; TEAM="${TEAM%\)}"
    SIGNING=(CODE_SIGN_STYLE=Manual "CODE_SIGN_IDENTITY=$SIGNING_IDENTITY" "DEVELOPMENT_TEAM=$TEAM" "OTHER_CODE_SIGN_FLAGS=--timestamp")
    SUFFIX=""
else
    SIGNING=(CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=)
    SUFFIX="-unsigned"
fi

xcodebuild -project Daydream.xcodeproj -scheme Daydream -configuration Release \
    -derivedDataPath "$DERIVED" -quiet build "${SIGNING[@]}"

APP="$DERIVED/Build/Products/Release/Daydream.app"
codesign --verify --deep --strict "$APP"

NOTARIZE=false
if [[ -n "${SIGNING_IDENTITY:-}" && -n "${NOTARY_KEY_PATH:-}" && -n "${NOTARY_KEY_ID:-}" && -n "${NOTARY_ISSUER:-}" ]]; then
    NOTARIZE=true
elif [[ -n "${SIGNING_IDENTITY:-}" ]]; then
    SUFFIX="-not-notarized"
fi

IMAGE="$OUT/Daydream-$VERSION$SUFFIX.dmg"
Scripts/dmg.sh --plain --app "$APP" --output "$IMAGE" >&2

if $NOTARIZE; then
    codesign --sign "$SIGNING_IDENTITY" --timestamp "$IMAGE"
    xcrun notarytool submit "$IMAGE" --key "$NOTARY_KEY_PATH" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER" --wait >&2
    xcrun stapler staple "$IMAGE" >&2
fi

echo "$IMAGE"
