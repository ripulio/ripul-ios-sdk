#!/bin/bash
# measure.sh [device type]…: what each iPhone gives an app, upright and on its side, read from its own simulator, for
# `RipulPhone.all` (docs/cms-phone-preview.md). With none named, every iPhone from the 12 up, and the Duo closed and open.
# Then: write.py <what this printed>
cd "$(dirname "$0")" || exit 1; export DEVELOPER_DIR=${DEVELOPER_DIR:-/Applications/Xcode-27.1.app/Contents/Developer}
APP=$(mktemp -d)/Model.app; mkdir -p "$APP"; ID=io.ripul.tests.phonemodel
xcrun -sdk iphonesimulator swiftc -parse-as-library -swift-version 5 -target arm64-apple-ios17.0-simulator Model.swift -o "$APP/Model" || exit 1
cat > "$APP/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?><!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd"><plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>$ID</string><key>CFBundleExecutable</key><string>Model</string><key>CFBundleName</key><string>Model</string><key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleVersion</key><string>1</string><key>CFBundleShortVersionString</key><string>1</string><key>UILaunchScreen</key><dict/><key>LSRequiresIPhoneOS</key><true/><key>MinimumOSVersion</key><string>17.0</string>
<key>UIDeviceFamily</key><array><integer>1</integer></array><key>UIApplicationSceneManifest</key><dict><key>UIApplicationSupportsMultipleScenes</key><false/></dict>
<key>UISupportedInterfaceOrientations</key><array><string>UIInterfaceOrientationPortrait</string><string>UIInterfaceOrientationLandscapeLeft</string><string>UIInterfaceOrientationLandscapeRight</string></array></dict></plist>
P
codesign -s - "$APP" >/dev/null 2>&1
one() { # device type
  local u="" ios; for ios in 27-1 27-0 26-4; do u=$(RIPUL_BORROW_SIMULATORS=off xcrun simctl create "model, throwaway" com.apple.CoreSimulator.SimDeviceType.$1 com.apple.CoreSimulator.SimRuntime.iOS-$ios 2>/dev/null | tail -1); [ ${#u} = 36 ] && break; done
  [ ${#u} = 36 ] || { echo "$1: no simulator"; return; }
  xcrun simctl boot $u >/dev/null 2>&1; xcrun simctl bootstatus $u -b >/dev/null 2>&1; xcrun simctl install $u "$APP"
  local poses="closed"; [ "$1" = iPhone-Duo ] && poses="closed open"
  for pose in $poses; do
    if [ $pose = open ]; then
      # Ripul Host makes this helper on a Mac where a Duo was folded from Ripul; FOLD names another.
      local fold=${FOLD:-$(ls -t ~/Library/Caches/io.ripul.mac/simulator-fold-2/*/ripul-fold 2>/dev/null | head -1)}
      [ -x "$fold" ] && xcrun simctl spawn $u "$fold" -position=open >/dev/null 2>&1 || { echo "$1: could not be unfolded here"; continue; }; sleep 3
    fi
    for hold in portrait landscapeRight; do echo "$1 $ios $pose: $(xcrun simctl launch --console-pty --terminate-running-process $u $ID -hold $hold 2>/dev/null | tr -d '\r' | grep MODEL | tr '\n' ' ')"; done
  done
  xcrun simctl shutdown $u >/dev/null 2>&1; xcrun simctl delete $u >/dev/null 2>&1
}
all=(iPhone-12-mini iPhone-12 iPhone-12-Pro iPhone-12-Pro-Max iPhone-13-mini iPhone-13 iPhone-13-Pro iPhone-13-Pro-Max iPhone-SE-3rd-generation iPhone-14 iPhone-14-Plus iPhone-14-Pro iPhone-14-Pro-Max
  iPhone-15 iPhone-15-Plus iPhone-15-Pro iPhone-15-Pro-Max iPhone-16e iPhone-16 iPhone-16-Plus iPhone-16-Pro iPhone-16-Pro-Max iPhone-17e iPhone-17 iPhone-Air iPhone-17-Pro iPhone-17-Pro-Max iPhone-18-Pro iPhone-18-Pro-Max iPhone-Duo)
[ $# -gt 0 ] && all=("$@"); N=${AT_ONCE:-3}
for ((w=0; w<N; w++)); do ( for ((i=w; i<${#all[@]}; i+=N)); do one "${all[$i]}"; done ) & done; wait
