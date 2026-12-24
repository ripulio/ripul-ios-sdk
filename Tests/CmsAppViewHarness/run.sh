#!/bin/bash
# UI checks for CmsAppView against the scratch site `tab-bar-iphone-scratch`
# (docs/cms-app-view.md). Borrow a simulator first and pass its UDID:
#   ripul-train acquire simulators os=26 type=iPhone --reason "…" --wait
#   PLAYGROUND_SITE_KEY=<the scratch site's publishable key> bash run.sh <udid> [screenshot dir]
# ONLY="<class[/test]> …" runs those alone. The museum that sells memberships needs no key:
#   ONLY="MembershipChecks AppStoreTests" bash run.sh <udid> [screenshot dir]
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
only=()
for one in ${ONLY:-}; do
  case "$one" in AppStoreTests*) only+=("-only-testing:$one") ;; *) only+=("-only-testing:CmsAppViewUITests/$one") ;; esac
done
[ -n "${ONLY:-}" ] || : "${PLAYGROUND_SITE_KEY:?set it to the publishable key of the scratch site}"
KEY="${PLAYGROUND_SITE_KEY:-}"
TEST_RUNNER_CMS_SHOTS="$SHOTS" TEST_RUNNER_PLAYGROUND_SITE_KEY="$KEY" xcodebuild test -project "$ROOT/CmsAppViewChecks.xcodeproj" -scheme CmsAppViewChecks \
  -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath "$DD" -parallel-testing-enabled NO PLAYGROUND_SITE_KEY="$KEY" ${only[@]+"${only[@]}"}
