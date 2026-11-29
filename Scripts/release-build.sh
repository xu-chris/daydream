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
#   • With SPARKLE_PUBLIC_KEY the app is told where to look for new versions (the release's
#     appcast.xml on GitHub) and which key their downloads must carry. With SPARKLE_PRIVATE_KEY
#     as well, the image is signed with that key and appcast.xml is written next to it — the
#     list of versions that installed copies of Daydream read.
#
# Everything to attach to the release ends up in build/release/. Prints the image's path last.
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
    # Without the last setting a plain build (as opposed to an archive) is given the entitlement
    # that lets a debugger attach, and Apple's notary service turns such an app down.
    SIGNING=(CODE_SIGN_STYLE=Manual "CODE_SIGN_IDENTITY=$SIGNING_IDENTITY" "DEVELOPMENT_TEAM=$TEAM" "OTHER_CODE_SIGN_FLAGS=--timestamp"
             CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO)
    SUFFIX=""
else
    SIGNING=(CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM=)
    SUFFIX="-unsigned"
fi

REPOSITORY="${GITHUB_REPOSITORY:-$(git remote get-url origin | sed -E 's#(git@github.com:|https://github.com/)##; s#\.git$##')}"
UPDATES=()
if [[ -n "${SPARKLE_PUBLIC_KEY:-}" ]]; then
    UPDATES=("SPARKLE_FEED_URL=https://github.com/$REPOSITORY/releases/latest/download/appcast.xml" "SPARKLE_PUBLIC_KEY=$SPARKLE_PUBLIC_KEY")
fi

rm -rf "$OUT"
xcodebuild -project Daydream.xcodeproj -scheme Daydream -configuration Release \
    -derivedDataPath "$DERIVED" -quiet build "${SIGNING[@]}" "${UPDATES[@]}"

APP="$DERIVED/Build/Products/Release/Daydream.app"

# Xcode signs the app and the framework it embeds, but not the helpers inside that framework
# (Sparkle's updater and its services arrive signed for nobody). Notarizing needs every one of
# them signed by us, from the inside out, and the app sealed again around the result.
if [[ -n "${SIGNING_IDENTITY:-}" ]]; then
    SPARKLE="$APP/Contents/Frameworks/Sparkle.framework"
    sign() { codesign --force --sign "$SIGNING_IDENTITY" --options runtime --timestamp "$@" }
    sign "$SPARKLE/Versions/B/XPCServices/Installer.xpc"
    sign --preserve-metadata=entitlements "$SPARKLE/Versions/B/XPCServices/Downloader.xpc"
    sign "$SPARKLE/Versions/B/Autoupdate"
    sign "$SPARKLE/Versions/B/Updater.app"
    sign "$SPARKLE"
    sign --preserve-metadata=entitlements "$APP"
fi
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
    NOTARY=(--key "$NOTARY_KEY_PATH" --key-id "$NOTARY_KEY_ID" --issuer "$NOTARY_ISSUER")
    SUBMISSION=$(xcrun notarytool submit "$IMAGE" "${NOTARY[@]}" --wait --output-format json)
    if [[ "$SUBMISSION" != *'"status":"Accepted"'* ]]; then
        # Apple's reasons, file by file: without them a refusal can't be fixed.
        echo "The notary service did not accept the image:" >&2
        ID=$(print -r -- "$SUBMISSION" | sed -n 's/.*"id":"\([^"]*\)".*/\1/p')
        [[ -n "$ID" ]] && xcrun notarytool log "$ID" "${NOTARY[@]}" >&2
        exit 1
    fi
    xcrun stapler staple "$IMAGE" >&2
fi

# The list of versions for copies of Daydream already installed: this release, its download and
# the signature that proves the download is ours.
if [[ -n "${SPARKLE_PRIVATE_KEY:-}" ]]; then
    SIGN="$DERIVED/SourcePackages/artifacts/sparkle/Sparkle/bin/sign_update"
    SIGNATURE=$(print -r -- "$SPARKLE_PRIVATE_KEY" | "$SIGN" --ed-key-file - "$IMAGE")
    cat > "$OUT/appcast.xml" <<APPCAST
<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>Daydream</title>
    <item>
      <title>Daydream $VERSION</title>
      <pubDate>$(LC_ALL=C date -u "+%a, %d %b %Y %H:%M:%S +0000")</pubDate>
      <sparkle:version>$BUILD</sparkle:version>
      <sparkle:shortVersionString>$VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>26.0</sparkle:minimumSystemVersion>
      <sparkle:releaseNotesLink>https://github.com/$REPOSITORY/releases/tag/v$VERSION</sparkle:releaseNotesLink>
      <enclosure url="https://github.com/$REPOSITORY/releases/download/v$VERSION/${IMAGE##*/}" $SIGNATURE type="application/octet-stream"/>
    </item>
  </channel>
</rss>
APPCAST
fi

echo "$IMAGE"
