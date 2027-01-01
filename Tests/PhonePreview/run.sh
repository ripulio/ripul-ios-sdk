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
#   run.sh flip <udid>        a header's settings on an iPhone simulator as it turns light and dark, held to the same started in each
#   run.sh box                a text with values among its words, typed in on the made-up site (App/BoxCheck.swift)
#   run.sh design             a design that several cards share, changed through its settings on the made-up site (App/DesignCheck.swift)
#   run.sh audit <site> <rows> <out>   what the settings say of everything on every page of a site kept in a file, in words (App/AuditCheck.swift)
#   run.sh forms <site> <rows>   every form of a site kept in a file: each part of it picked, each name on it tapped (App/FormCheck.swift)
#   run.sh compare <buttons|boxes|question file> <site> [out]   what a question finds on a site kept in a file, by how it looks; with a folder, pictures of them and a list (App/CompareCheck.swift)
#   run.sh pages <before> <after> <rows> <out>   every page of two copies of a site, light and dark, and what differs (App/PagesCheck.swift, pages.py)
#   run.sh list               pictures of the Mac's list of sites and its folders, light and dark (App/ListCheck.swift)
#   run.sh record <udid>      record an iPhone 17 simulator's popovers again, after an iOS that moves them
#   run.sh model <udid>       an iPhone simulator's size, safe area, corner and tab bar, for RipulPhone.all
#
# Built in $RIPUL_PHONE_PREVIEW_BUILD, or a folder in /tmp.
set -uo pipefail
cd "$(dirname "$0")"
export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode-27.3.app/Contents/Developer}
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
  flip) udid=$2; logs="$BUILD/logs"; [ -n "${RIPUL_PHONE_PREVIEW_BUILT:-}" ] || build "generic/platform=iOS Simulator"
    xcrun simctl install "$udid" "$BUILD/Build/Products/Debug-iphonesimulator/PhonePreview.app"
    turn() { xcrun simctl ui "$udid" appearance "$1"; sleep 2.5; xcrun simctl io "$udid" screenshot --type=png "$logs/flip-$2.png" > /dev/null 2>&1; }
    for first in dark light; do
      [ $first = dark ] && other=light || other=dark
      xcrun simctl ui "$udid" appearance $first; : > "$logs/flip.log"
      xcrun simctl launch --console-pty --terminate-running-process "$udid" io.ripul.tests.phonepreview -mode panel -site jobs -page job -taps Tesco -dark system > "$logs/flip.log" 2>&1 & console=$!
      for _ in $(seq 60); do sleep 0.5; grep -q "^PANEL" "$logs/flip.log" && break; done
      # Two pictures of nothing are the same too.
      grep -q "^PANEL" "$logs/flip.log" || { echo "the settings never opened"; kill $console 2>/dev/null; exit 1; }
      turn $first $first; turn $other $other-turned; turn $first $first-back
      kill $console 2>/dev/null
    done
    python3 same.py "$logs"/flip-dark{,-turned}.png "$logs"/flip-light{,-turned}.png "$logs"/flip-dark{,-back}.png "$logs"/flip-light{,-back}.png ;;
  box) [ -n "${RIPUL_PHONE_PREVIEW_BUILT:-}" ] || build "platform=macOS,variant=Mac Catalyst"
    run box 80 -mode box; grep "^BOX" "$BUILD/logs/box.log"; grep -q "^BOX all is well" "$BUILD/logs/box.log" ;;
  design) [ -n "${RIPUL_PHONE_PREVIEW_BUILT:-}" ] || build "platform=macOS,variant=Mac Catalyst"
    run design 80 -mode design; grep "^DESIGN" "$BUILD/logs/design.log"; grep -q "^DESIGN all is well" "$BUILD/logs/design.log" ;;
  audit) [ -n "${RIPUL_PHONE_PREVIEW_BUILT:-}" ] || build "platform=macOS,variant=Mac Catalyst"
    mkdir -p "$4"; for part in 0 1 2 3; do run "audit$part" 110 -mode audit -site "$2" -rows "$3" -out "$4" -part "$part/4" & done; wait
    grep -h "^AUDIT" "$BUILD"/logs/audit?.log ;;
  forms) [ -n "${RIPUL_PHONE_PREVIEW_BUILT:-}" ] || build "platform=macOS,variant=Mac Catalyst"
    for part in 0 1 2 3 4; do run "forms$part" 240 -mode form -walk 1 -site "$2" -rows "$3" -part "$part/5" & done; wait
    grep -hE "^(WALK|UNFRAMED|WRONG|UNOPENED .)" "$BUILD"/logs/forms?.log | sort; ! grep -qhE "^WRONG" "$BUILD"/logs/forms?.log ;;
  compare) [ -n "${RIPUL_PHONE_PREVIEW_BUILT:-}" ] || build "platform=macOS,variant=Mac Catalyst"
    run "compare-$2" 180 -mode compare -kind "$2" -site "$3" -out "${4:-}"; grep -E "^(LOOK|NAME|COMPARE)" "$BUILD/logs/compare-$2.log"; grep -q "^COMPARE" "$BUILD/logs/compare-$2.log" ;;
  pages) [ -n "${RIPUL_PHONE_PREVIEW_BUILT:-}" ] || build "platform=macOS,variant=Mac Catalyst"
    for look in "" 1; do for copy in before after; do
      [ $copy = before ] && site=$2 || site=$3; to="$5/$copy${look:+-dark}"; mkdir -p "$to"; rm -f "$to"/*.png
      for part in 0 1 2 3; do run "pages-$copy$look-$part" 280 -mode pages -site "$site" -rows "$4" -out "$to" -dark "$look" -part "$part/4" & done; wait
      cat "$BUILD/logs/pages-$copy$look"-?.log | grep -E "^NOT OPENED"
    done; done
    python3 pages.py "$5/before" "$5/after" "$5/before-dark" "$5/after-dark" ;;
  list) build "platform=macOS,variant=Mac Catalyst"
    for look in "" 1; do run "list$look" 40 -mode list -out "$BUILD/logs" -dark "$look"; grep "^LIST" "$BUILD/logs/list$look.log"; done; ls "$BUILD/logs"/list-*.png ;;
  check)
    [ -x "$APP" ] && [ -n "${RIPUL_PHONE_PREVIEW_BUILT:-}" ] || build "platform=macOS,variant=Mac Catalyst"
    for part in 0 1 2 3; do run "popovers$part" 60 -mode popovers -part "$part/4" & done; wait
    python3 compare.py iphone-17-ios-26.4.txt "$BUILD"/logs/popovers?.log ;;
  *) sed -n '2,24p' run.sh; exit 2 ;;
esac
