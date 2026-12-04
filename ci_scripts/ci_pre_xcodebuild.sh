#!/bin/zsh
# Xcode Cloud runs this before it builds.
#
# Xcode Cloud is Daydream's CI: its build of each push, with the package's tests run here first,
# is what Scripts/check.sh does locally, and its result on main is what starts a release (see
# .github/workflows/release.yml). A failing test fails the build.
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

# Once per workflow, with the build: an archive or a test run of the same commit has had them.
# Scripts/release-build.sh calls this script too, with no action, after they have passed here.
case "${CI_XCODEBUILD_ACTION:-}" in
    ""|archive|test-without-building|analyze) ;;
    *)
        echo "== Tests (DaydreamCore)"
        swift test --package-path Packages/DaydreamCore ;;
esac
