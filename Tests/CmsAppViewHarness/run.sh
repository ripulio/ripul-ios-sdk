#!/bin/bash
# UI checks for CmsAppView against the scratch site `tab-bar-iphone-scratch`
# (docs/cms-app-view.md). Borrow a simulator first and pass its UDID:
#   ripul-train acquire simulators os=26 type=iPhone --reason "…" --wait
#   PLAYGROUND_SITE_KEY=<the scratch site's publishable key> bash run.sh <udid> [screenshot dir]
# ONLY="<class[/test]> …" runs those alone. The museum that sells memberships needs no key:
#   ONLY="MembershipChecks AppStoreTests" bash run.sh <udid> [screenshot dir]
# Nor does the guide who adds tours from a calendar: ONLY="CalendarChecks NavigatorChecks AppStoreTests/NotificationTests", nor a page with a chat and an embed: ONLY="EmbedChecks", nor one with figures, tabs that show pages and a diary: ONLY="FigureChecks", nor one that books guides and is paid: ONLY="VisitChecks", nor one of maps: ONLY="MapChecks", nor one with forms to finish later: ONLY="KeptFormChecks" (LOOK=dark or largest draws it so)
# RESULTS=<path>.xcresult keeps the run's pictures: xcrun xcresulttool export attachments --path … --output-path …
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
UDID="${1:?simulator UDID}"
SHOTS="${2:-/tmp/cms-app-view-shots}"
mkdir -p "$SHOTS"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode-27.1.app/Contents/Developer}"
# A throwaway DerivedData outside the sanctioned paths, removed when done. One for each checkout: two chats' runs would
# otherwise build into the same one, and the first to end would delete it.
DD="/tmp/ripul-cms-app-view-tests-$(printf %s "$ROOT" | shasum | cut -c1-8)"
trap 'rm -rf "$DD"' EXIT
# A photo of a code, for a simulator has no camera to scan one with.
case "${ONLY:-}" in *FormChecks*) xcrun simctl addmedia "$UDID" "$ROOT/FormCode.png"; xcrun simctl location "$UDID" set 51.5136,-0.0984 ;; esac
xcodegen generate --spec "$ROOT/project.yml"
only=()
for one in ${ONLY:-}; do
  case "$one" in AppStoreTests*) only+=("-only-testing:$one") ;; *) only+=("-only-testing:CmsAppViewUITests/$one") ;; esac
done
[ -n "${ONLY:-}" ] || : "${PLAYGROUND_SITE_KEY:?set it to the publishable key of the scratch site}"
KEY="${PLAYGROUND_SITE_KEY:-}"
TEST_RUNNER_CMS_SHOTS="$SHOTS" TEST_RUNNER_CMS_LOOK="${LOOK:-light}" TEST_RUNNER_PLAYGROUND_SITE_KEY="$KEY" xcodebuild test -project "$ROOT/CmsAppViewChecks.xcodeproj" -scheme CmsAppViewChecks ${RESULTS:+-resultBundlePath "$RESULTS"} \
  -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath "$DD" -parallel-testing-enabled NO PLAYGROUND_SITE_KEY="$KEY" ${only[@]+"${only[@]}"}
