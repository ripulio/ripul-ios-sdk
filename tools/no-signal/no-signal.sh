#!/bin/bash
# no-signal.sh install <udid> <Some.app> | open <udid> <bundle id> [off] | off <udid> | on <udid> | log <udid> [minutes]
# Takes the signal away from one app in a simulator and gives it back. See README.md.
set -e
here="$(cd "$(dirname "$0")" && pwd)"; cmd="$1"; udid="$2"
[ -n "$udid" ] || { sed -n '2,3p' "$0"; exit 2; }
case "$cmd" in
  install)
    app="$3"; [ -d "$app" ] || { echo "no app at $app"; exit 2; }
    work="$(mktemp -d "${TMPDIR:-/tmp}/no-signal.XXXXXX")"; trap 'rm -rf "$work"' EXIT
    copy="$work/$(basename "$app")"; cp -R "$app" "$copy"; mkdir -p "$copy/Frameworks"
    xcrun --sdk iphonesimulator clang -arch arm64 -mios-simulator-version-min=17.0 -fobjc-arc -dynamiclib \
      -framework Foundation -install_name @rpath/nosignal.dylib -o "$copy/Frameworks/nosignal.dylib" "$here/nosignal.m"
    codesign -f -s - "$copy/Frameworks/nosignal.dylib" 2>/dev/null
    codesign -f -s - --preserve-metadata=entitlements,identifier,flags "$copy" 2>/dev/null
    xcrun simctl install "$udid" "$copy"; echo "installed: open it with '$0 open $udid <bundle id>'" ;;
  open)
    xcrun simctl terminate "$udid" "$3" 2>/dev/null || true
    [ "$4" = off ] && export SIMCTL_CHILD_NOSIGNAL=1
    SIMCTL_CHILD_DYLD_INSERT_LIBRARIES=@executable_path/Frameworks/nosignal.dylib xcrun simctl launch "$udid" "$3" ;;
  off) xcrun simctl spawn "$udid" notifyutil -p nosignal.on 2>/dev/null; echo "no signal, $(date +%T)" ;;
  on)  xcrun simctl spawn "$udid" notifyutil -p nosignal.off 2>/dev/null; echo "signal back, $(date +%T)" ;;
  log) xcrun simctl spawn "$udid" log show --last "${3:-2}m" --style compact --predicate 'eventMessage CONTAINS "[nosignal]"' 2>/dev/null \
         | grep '\[nosignal\]' | grep -v 'predicate' | sed -E 's/ Df .*\[nosignal\]//' ;;
  *) sed -n '2,3p' "$0"; exit 2 ;;
esac
