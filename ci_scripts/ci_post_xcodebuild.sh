#!/bin/zsh
# Xcode Cloud runs this after each of its actions.
#
# When an archive has succeeded and its commit is a release, the app is packed as a disk
# image and attached to that release on GitHub, next to the image GitHub built itself.
#
# Needs, in Xcode Cloud:
#   • an Archive action in the workflow, with Deployment Preparation set to "None" (the other
#     choices sign for TestFlight and the App Store; there is none for Developer ID);
#   • under Shared Environment Variables, a secret GITHUB_TOKEN: a fine-grained token for
#     this repository with "Contents: read and write", which is what attaching a file takes.
# The workflow may start on pushes to main or on tag changes (v*); both are handled.
#
# Xcode Cloud can notarize a Mac app with a post-action, but Apple's documentation doesn't say
# that this happens before this script runs: the image attached here may be un-notarized. The
# image the Release workflow builds on GitHub is the one that is signed and notarized.
set -euo pipefail

if [[ "${CI_XCODEBUILD_ACTION:-}" != "archive" || "${CI_XCODEBUILD_EXIT_CODE:-1}" != "0" ]]; then
    exit 0
fi
if [[ -z "${GITHUB_TOKEN:-}" ]]; then
    echo "GITHUB_TOKEN is not set (Xcode Cloud → Shared Environment Variables, as a secret); nothing is attached."
    exit 0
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

REPOSITORY="$(git remote get-url origin | sed -E 's#(git@github.com:|https://github.com/)##; s#\.git$##')"
API="https://api.github.com/repos/$REPOSITORY"
AUTH=(-H "Authorization: Bearer $GITHUB_TOKEN" -H "Accept: application/vnd.github+json" -H "X-GitHub-Api-Version: 2022-11-28")

# Which release this build belongs to: the tag it was started for — or, for a build started by
# a push to a branch, the release tag that points at the same commit. That tag is made by the
# Release workflow once its own build has succeeded, which can be a quarter of an hour after
# the push, so it is waited for (up to 25 minutes); a commit that is never released simply has
# nothing to attach to.
TAG=""
if [[ "${CI_TAG:-}" =~ '^v[0-9]+\.[0-9]+\.[0-9]+$' ]]; then
    TAG="$CI_TAG"
else
    for attempt in {1..75}; do
        TAG=$(curl --silent --fail "${AUTH[@]}" "$API/tags?per_page=30" | COMMIT="${CI_COMMIT:-}" /usr/bin/python3 -c '
import json, os, re, sys
for tag in json.load(sys.stdin):
    if tag["commit"]["sha"] == os.environ["COMMIT"] and re.fullmatch(r"v\d+\.\d+\.\d+", tag["name"]):
        print(tag["name"]); break' 2>/dev/null) || true
        [[ -n "$TAG" ]] && break
        sleep 20
    done
fi
if [[ -z "$TAG" ]]; then
    echo "This commit is not a release; nothing to attach."
    exit 0
fi

IMAGE="$CI_DERIVED_DATA_PATH/Daydream-${TAG#v}-xcode-cloud.dmg"
Scripts/dmg.sh --plain --app "$APP" --output "$IMAGE"

# The release may be a moment behind the tag: ask a few times.
RELEASE=""
for attempt in 1 2 3 4 5 6; do
    RELEASE=$(curl --silent --fail "${AUTH[@]}" "$API/releases/tags/$TAG" | /usr/bin/python3 -c 'import json,sys; print(json.load(sys.stdin)["id"])' 2>/dev/null) && break
    sleep 10
done
if [[ -z "$RELEASE" ]]; then
    echo "No release for $TAG on GitHub." >&2
    exit 1
fi

curl --silent --show-error --fail "${AUTH[@]}" -H "Content-Type: application/x-apple-diskimage" \
    --data-binary @"$IMAGE" \
    "https://uploads.github.com/repos/$REPOSITORY/releases/$RELEASE/assets?name=${IMAGE##*/}" >/dev/null
echo "Attached ${IMAGE##*/} to release $TAG."
