#!/bin/bash
# The drawn chat text's checks (NativeChatDrawnTextTests and the performance defaults) on Mac
# Catalyst. Build products go to /tmp and are removed by the daily tmp cleaner.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode-27.1.app/Contents/Developer}"
xcodegen generate --spec "$ROOT/project.yml"
xcodebuild test -project "$ROOT/DrawnTextChecks.xcodeproj" -scheme DrawnTextChecks \
  -destination 'platform=macOS,variant=Mac Catalyst' -derivedDataPath /tmp/ripul-drawn-text-tests \
  -parallel-testing-enabled NO "$@"
