#!/bin/bash
# Does the Mac's phone preview put things where an iPhone does? (README.md)
#
#   run.sh                    build for this Mac and compare every popover with the iPhone's record
#   run.sh build              only build it for this Mac
#   run.sh phone-build        only build it for an iPhone simulator, on whichever Mac that is
#   run.sh site <args…>       a site in the preview, driven by -do (App/Driver.swift)
#   run.sh theme <args…>      a site's theme editor, driven by -do (App/ThemeHarness.swift)
#   run.sh words -cms <id> -key <key> -origin <its origin>   tap every word on every page of a public site (App/WordsCheck.swift)
#   run.sh panel -cms <id> -key <key> -origin <its origin> -kinds <kinds>   pictures of the Mac's settings, light and dark (App/PanelCheck.swift)
#   run.sh panel -site jobs -taps KFC -kinds cards,text      the same on a made-up site, with no key (App/JobsSite.swift). -tall 1500: more of them at once
#   run.sh phone-panel <udid> <the same>                     and on an iPhone simulator
#   run.sh list               pictures of the Mac's list of sites and its folders, light and dark (App/ListCheck.swift)
#   run.sh record <udid>      record an iPhone 17 simulator's popovers again, after an iOS that moves them
#   run.sh model <udid>       an iPhone simulator's size, safe area, corner and tab bar, for RipulPhone.all
#
# Built in $RIPUL_PHONE_PREVIEW_BUILD, or a folder in /tmp.
set -uo pipefail
cd "$(dirname "$0")"
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode-27.1.app/Contents/Developer}
BUILD=${RIPUL_PHONE_PREVIEW_BUILD:-/tmp/ripul-phone-preview}
APP="$BUILD/Build/Products/Debug-maccatalyst/PhonePreview.app/Contents/MacOS/PhonePreview"
mkdir -p "$BUILD/logs"

build() { # <destination>
  xcodegen generate --quiet || exit 1
  xcodebuild -project PhonePreview.xcodeproj -scheme PhonePreview -configuration Debug -destination "$1" -derivedDataPath "$BUILD" \
    ONLY_ACTIVE_ARCH=YES COMPILER_INDEX_STORE_ENABLE=NO -skipPackagePluginValidation -skipMacroValidation build > "$BUILD/logs/build.log" 2>&1 && return
  grep -E "error:" "$BUILD/logs/build.log" | sort -u | head -20; exit 1
}

# Runs the Mac app until it says END, for at most <seconds>, then stops it.
run() { # <log> <seconds> <args…>
  local log="$BUILD/logs/$1.log" limit=$(($2 * 2)); shift 2
  "$APP" "$@" > "$log" 2>&1 & local app=$!
  for _ in $(seq $limit); do sleep 0.5; kill -0 $app 2>/dev/null || break; grep -q "^END" "$log" && break; done
  kill $app 2>/dev/null
  grep -E "^EXCEPTION" "$log" | head -3
}

on_simulator() { # <udid> <mode>
  build "platform=iOS Simulator,id=$1"
  xcrun simctl install "$1" "$BUILD/Build/Products/Debug-iphonesimulator/PhonePreview.app"
  xcrun simctl launch --console-pty --terminate-running-process "$1" io.ripul.tests.phonepreview -mode "$2" > "$BUILD/logs/$2.txt" 2>&1 & local console=$!
  for _ in $(seq 180); do sleep 0.5; grep -q "^END" "$BUILD/logs/$2.txt" && break; done
  kill $console 2>/dev/null
  tr -d '\r' < "$BUILD/logs/$2.txt" | sed -n '/^BEGIN/,/^END/p;/^MODEL/p'
}

case "${1:-check}" in
  build) build "platform=macOS,variant=Mac Catalyst" ;;
  phone-build) build "generic/platform=iOS Simulator" ;;
  record) on_simulator "$2" popovers > iphone.new.txt && mv iphone.new.txt iphone-17-ios-26.4.txt && git diff --stat -- iphone-17-ios-26.4.txt ;;
  model) on_simulator "$2" model ;;
  site|theme) mode=$1; shift; run $mode 90 -mode $mode -out "$BUILD/logs" "$@"; cat "$BUILD/logs/$mode.log"; ls "$BUILD/logs"/*.png 2>/dev/null ;;
  words) shift; [ -n "${RIPUL_PHONE_PREVIEW_BUILT:-}" ] || build "platform=macOS,variant=Mac Catalyst"
    run words 240 -mode words "$@"; grep -E "^(PAGE|KIND|MISSED|NOT|WORDS)" "$BUILD/logs/words.log"; ! grep -qE "^MISSED|NOT OPENED" "$BUILD/logs/words.log" ;;
  panel) shift; [ -n "${RIPUL_PHONE_PREVIEW_BUILT:-}" ] || build "platform=macOS,variant=Mac Catalyst"
    for look in "" 1; do run "panel$look" 60 -mode panel -out "$BUILD/logs" -dark "$look" "$@" & done; wait
    for look in "" 1; do grep -E "^(PANEL|none|no phone|EXCEPTION)" "$BUILD/logs/panel$look.log"; done; ls "$BUILD/logs"/panel-*.png ;;
  phone-panel) udid=$2; shift 2
    [ -n "${RIPUL_PHONE_PREVIEW_BUILT:-}" ] || build "platform=iOS Simulator,id=$udid"
    xcrun simctl install "$udid" "$BUILD/Build/Products/Debug-iphonesimulator/PhonePreview.app"
    for look in "" 1; do
      xcrun simctl launch --console-pty --terminate-running-process "$udid" io.ripul.tests.phonepreview -mode panel -out "$BUILD/logs" -dark "$look" "$@" > "$BUILD/logs/phone-panel$look.log" 2>&1 & console=$!
      for _ in $(seq 100); do sleep 0.5; grep -q "^END" "$BUILD/logs/phone-panel$look.log" && break; done
      kill $console 2>/dev/null
      grep -E "^(PANEL|none|no phone|EXCEPTION)" "$BUILD/logs/phone-panel$look.log"
    done; ls "$BUILD/logs"/panel-*.png ;;
  list) build "platform=macOS,variant=Mac Catalyst"
    for look in "" 1; do run "list$look" 40 -mode list -out "$BUILD/logs" -dark "$look"; grep "^LIST" "$BUILD/logs/list$look.log"; done; ls "$BUILD/logs"/list-*.png ;;
  check)
    [ -x "$APP" ] && [ -n "${RIPUL_PHONE_PREVIEW_BUILT:-}" ] || build "platform=macOS,variant=Mac Catalyst"
    for part in 0 1 2 3; do run "popovers$part" 60 -mode popovers -part "$part/4" & done; wait
    python3 compare.py iphone-17-ios-26.4.txt "$BUILD"/logs/popovers?.log ;;
  *) sed -n '2,17p' run.sh; exit 2 ;;
esac
