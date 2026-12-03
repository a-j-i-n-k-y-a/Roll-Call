#!/bin/sh
# Roll Call in one command.
#
#   ./install.sh          build it, connect it to Claude Code, start it now and at every login
#   ./install.sh check    report whether each part is in place (changes nothing)
#   ./install.sh remove   undo everything this script did
#
# It never needs sudo and never asks a question, so a person or an agent can run it as is.
cd "$(dirname "$0")" || exit 1
APP="build/RollCall.app"
LABEL="local.rollcall.widget"
DIR="$HOME/.rollcall"

# Prints one line per part. Returns 0 only when every part is in place.
check() {
  bad=0
  line() {  # line <ok|no> <what> <how to fix>
    if [ "$1" = ok ]; then echo "ok       $2"; else echo "MISSING  $2  ->  $3"; bad=1; fi
  }
  [ -x "$APP/Contents/MacOS/RollCall" ] && s=ok || s=no
  line $s "app is built" "./install.sh"
  pgrep -x RollCall >/dev/null && [ -S "$DIR/sock" ] && s=ok || s=no
  line $s "app is running" "open $APP"
  grep -q "rollcall-send" "$HOME/.claude/settings.json" 2>/dev/null && [ -x "$DIR/rollcall-send" ] && s=ok || s=no
  line $s "Claude Code is connected (hooks)" "./install-hooks.sh"
  [ -f "$HOME/Library/LaunchAgents/$LABEL.plist" ] && s=ok || s=no
  line $s "starts at login" "./install-background.sh"
  if [ -d "$APP" ]; then
    codesign -dvv "$APP" 2>&1 | grep -q "Authority=Roll Call Local Signing" && s=ok || s=no
    line $s "signed with a fixed identity (permission is asked once, not on every rebuild)" "./setup-signing.sh && ./build.sh"
  fi
  return $bad
}

case "$1" in
check)
  check
  exit $?
  ;;
remove)
  ./install-hooks.sh remove
  ./install-background.sh remove
  pkill -x RollCall 2>/dev/null
  # The signing keychain was added to the keychain search list; delete-keychain takes it off again.
  [ -f "$DIR/signing.keychain-db" ] && security delete-keychain "$DIR/signing.keychain-db" 2>/dev/null
  rm -rf "$DIR"
  echo "Roll Call is removed. You can delete this folder."
  exit 0
  ;;
"") ;;
*)
  echo "usage: ./install.sh [check|remove]"
  exit 2
  ;;
esac

# 1. Is this a Mac that can build it?
fail() { echo "CANNOT INSTALL: $1"; echo "Fix: $2"; exit 1; }
[ "$(uname -s)" = Darwin ] || fail "Roll Call is a macOS app." "run this on a Mac"
[ "$(uname -m)" = arm64 ] || fail "this Mac has an Intel chip; Roll Call needs Apple Silicon." "none yet"
[ "$(sw_vers -productVersion | cut -d. -f1)" -ge 14 ] || fail "macOS $(sw_vers -productVersion) is too old." "update to macOS 14 or later"
xcode-select -p >/dev/null 2>&1 && command -v swiftc >/dev/null 2>&1 \
  || fail "Apple's command line tools are not installed." "run  xcode-select --install  , finish the installer window, then run ./install.sh again"

# 2. Build, connect, start.
set -e
echo "1/3 Building the app..."
./build.sh
echo "2/3 Connecting Claude Code..."
./install-hooks.sh
echo "3/3 Starting Roll Call, now and at every login..."
./install-background.sh
set +e

# 3. Make sure it really came up.
n=0
while [ $n -lt 20 ] && ! [ -S "$DIR/sock" ]; do sleep 0.5; n=$((n + 1)); done
echo
if check; then
  echo
  echo "Roll Call is installed and running. Look for the widget at the top right of your screen."
  echo "Next: restart any Claude Code session that was already open, so it shows up as a card."
else
  echo
  echo "Roll Call did not install fully. The MISSING lines above say what to run."
  exit 1
fi
