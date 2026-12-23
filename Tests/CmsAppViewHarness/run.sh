#!/bin/bash
# UI checks for CmsAppView against the scratch site `tab-bar-iphone-scratch`
# (docs/cms-app-view.md). Borrow a simulator first and pass its UDID:
#   ripul-train acquire simulators os=26 type=iPhone --reason "…" --wait
#   PLAYGROUND_SITE_KEY=<the scratch site's publishable key> bash run.sh <udid> [screenshot dir]
# ONLY=<class[/test]> runs that alone.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
UDID="${1:?simulator UDID}"
SHOTS="${2:-/tmp/cms-app-view-shots}"
mkdir -p "$SHOTS"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode-27.1.app/Contents/Developer}"
# A throwaway DerivedData outside the sanctioned paths, removed when done.
DD=/tmp/ripul-cms-app-view-tests
trap 'rm -rf "$DD"' EXIT
xcodegen generate --spec "$ROOT/project.yml"
TEST_RUNNER_CMS_SHOTS="$SHOTS" TEST_RUNNER_PLAYGROUND_SITE_KEY="${PLAYGROUND_SITE_KEY:?set it to the publishable key of the scratch site}" xcodebuild test -project "$ROOT/CmsAppViewChecks.xcodeproj" -scheme CmsAppViewChecks \
  -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath "$DD" -parallel-testing-enabled NO PLAYGROUND_SITE_KEY="$PLAYGROUND_SITE_KEY" ${ONLY:+"-only-testing:CmsAppViewUITests/$ONLY"}
