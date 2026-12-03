#!/bin/sh
# Builds build/RollCall.app with the Swift compiler only (no package manager, no Xcode project).
set -e
cd "$(dirname "$0")"
APP="build/RollCall.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
swiftc -O -swift-version 5 -target arm64-apple-macos14.0 Sources/*.swift -o "$APP/Contents/MacOS/RollCall"
cp Info.plist "$APP/Contents/Info.plist"

# Sign with the same certificate every time, so macOS keeps the permissions you granted
# (Automation, used by the jump button). An ad-hoc signature changes on every build and loses them.
KC="$HOME/.rollcall/signing.keychain-db"
./setup-signing.sh >/dev/null
security unlock-keychain -p "$(cat "$HOME/.rollcall/signing-pass")" "$KC"
if codesign --force -s "Roll Call Local Signing" "$APP" >/dev/null 2>&1; then
  SIGNED="signed as Roll Call Local Signing"
else
  codesign --force -s - "$APP" >/dev/null 2>&1
  SIGNED="WARNING: ad-hoc signed, permissions will need to be granted again"
fi
/usr/bin/clang -O2 -Wall -o build/rollcall-send hook/rollcall-send.c
echo "built $APP and build/rollcall-send ($SIGNED)"

# If Roll Call is installed to run in the background, restart it so the new build is the one running.
if launchctl print "gui/$(id -u)/local.rollcall.widget" >/dev/null 2>&1; then
  launchctl kickstart -k "gui/$(id -u)/local.rollcall.widget" >/dev/null
  echo "restarted the background Roll Call"
fi
