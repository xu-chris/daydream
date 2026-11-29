#!/bin/zsh
# Xcode Cloud runs this before it builds.
#
# A build of a release tag (v1.2.3) carries that version; every build carries Xcode Cloud's
# build number. The project file itself keeps a placeholder version, so that a release never
# needs a commit that only changes a number.
set -euo pipefail
cd "$CI_PRIMARY_REPOSITORY_PATH"

PROJECT="Daydream.xcodeproj/project.pbxproj"

if [[ "${CI_TAG:-}" =~ '^v([0-9]+\.[0-9]+\.[0-9]+)$' ]]; then
    VERSION="${match[1]}"
    sed -i '' -E "s/MARKETING_VERSION = [^;]+;/MARKETING_VERSION = $VERSION;/" "$PROJECT"
    echo "Version $VERSION, from tag $CI_TAG"
fi
if [[ -n "${CI_BUILD_NUMBER:-}" ]]; then
    sed -i '' -E "s/CURRENT_PROJECT_VERSION = [^;]+;/CURRENT_PROJECT_VERSION = $CI_BUILD_NUMBER;/" "$PROJECT"
    echo "Build $CI_BUILD_NUMBER"
fi
