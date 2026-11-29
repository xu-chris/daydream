#!/bin/zsh
# Xcode Cloud runs this after each of its actions.
#
# When the archive of a release tag has succeeded, the app is packed as a disk image and
# attached to that tag's release on GitHub — the release the Release workflow published.
#
# Needs, in the Xcode Cloud workflow:
#   • a start condition for tag changes (v*), and an Archive action distributed with Developer ID
#     (so the app is signed and notarized for download);
#   • a secret environment variable GITHUB_TOKEN: a fine-grained token for this repository
#     with "Contents: read and write", which is what attaching a file to a release takes.
set -euo pipefail

if [[ "${CI_XCODEBUILD_ACTION:-}" != "archive" || "${CI_XCODEBUILD_EXIT_CODE:-1}" != "0" ]]; then
    exit 0
fi
if [[ ! "${CI_TAG:-}" =~ '^v[0-9]+\.[0-9]+\.[0-9]+$' ]]; then
    echo "Not a release tag; nothing to attach."
    exit 0
fi
if [[ -z "${GITHUB_TOKEN:-}" ]]; then
    echo "GITHUB_TOKEN is not set in this workflow; the build can't be attached to the release." >&2
    exit 1
fi
cd "$CI_PRIMARY_REPOSITORY_PATH"

# The app as it is meant to be downloaded: signed with Developer ID and notarized, if the
# workflow distributes that way; otherwise the app from the archive itself.
APP=""
for folder in "${CI_DEVELOPER_ID_SIGNED_APP_PATH:-}" "${CI_ARCHIVE_PATH:-}/Products/Applications"; do
    [[ -d "$folder/Daydream.app" ]] && { APP="$folder/Daydream.app"; break; }
done
if [[ -z "$APP" ]]; then
    echo "No Daydream.app in this build's results." >&2
    exit 1
fi

IMAGE="$CI_DERIVED_DATA_PATH/Daydream-${CI_TAG#v}.dmg"
Scripts/dmg.sh --plain --app "$APP" --output "$IMAGE"

# The repository this build came from, as owner/name.
REPOSITORY="$(git remote get-url origin | sed -E 's#(git@github.com:|https://github.com/)##; s#\.git$##')"

API="https://api.github.com/repos/$REPOSITORY"
AUTH=(-H "Authorization: Bearer $GITHUB_TOKEN" -H "Accept: application/vnd.github+json" -H "X-GitHub-Api-Version: 2022-11-28")

# The release may be a moment behind the tag: ask a few times.
RELEASE=""
for attempt in 1 2 3 4 5 6; do
    RELEASE=$(curl --silent --fail "${AUTH[@]}" "$API/releases/tags/$CI_TAG" | /usr/bin/python3 -c 'import json,sys; print(json.load(sys.stdin)["id"])' 2>/dev/null) && break
    sleep 10
done
if [[ -z "$RELEASE" ]]; then
    echo "No release for $CI_TAG on GitHub." >&2
    exit 1
fi

curl --silent --show-error --fail "${AUTH[@]}" -H "Content-Type: application/x-apple-diskimage" \
    --data-binary @"$IMAGE" \
    "https://uploads.github.com/repos/$REPOSITORY/releases/$RELEASE/assets?name=${IMAGE##*/}" >/dev/null
echo "Attached ${IMAGE##*/} to release $CI_TAG."
