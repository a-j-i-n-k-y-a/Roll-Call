#!/bin/sh
# Makes Roll Call run in the background: started at login, restarted if it crashes.
#
# 1. Writes a LaunchAgent (a small file macOS reads at login) that points at build/RollCall.app.
# 2. Stops any copy that is running now, then hands the app to macOS to start and look after.
# "Quit Roll Call" in the menu bar still quits it until the next login.
#
# Undo with:  ./install-background.sh remove
set -e
cd "$(dirname "$0")"
LABEL="local.rollcall.widget"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
BIN="$(pwd)/build/RollCall.app/Contents/MacOS/RollCall"
DOMAIN="gui/$(id -u)"

launchctl bootout "$DOMAIN/$LABEL" 2>/dev/null || true
if [ "$1" = "remove" ]; then
  rm -f "$PLIST"
  echo "Roll Call no longer starts at login"
  exit 0
fi

[ -x "$BIN" ] || { echo "build the app first: ./build.sh"; exit 1; }
mkdir -p "$HOME/Library/LaunchAgents"
cat > "$PLIST" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key><string>$LABEL</string>
  <key>ProgramArguments</key><array><string>$BIN</string></array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><dict><key>SuccessfulExit</key><false/></dict>
  <key>LimitLoadToSessionType</key><string>Aqua</string>
  <key>ProcessType</key><string>Interactive</string>
</dict>
</plist>
EOF

pkill -x RollCall 2>/dev/null || true
sleep 1
launchctl bootstrap "$DOMAIN" "$PLIST"
echo "Roll Call now starts at login and is running in the background"
