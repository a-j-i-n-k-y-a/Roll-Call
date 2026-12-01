#!/bin/sh
# Connects Claude Code to Roll Call.
#
# 1. Copies build/rollcall-send into ~/.rollcall/ (the hooks run it from there).
# 2. Adds Roll Call's hook entries to ~/.claude/settings.json, keeping every other
#    hook you already have. Your old settings.json is saved as settings.json.bak.
#
# Undo with:  ./install-hooks.sh remove
set -e
cd "$(dirname "$0")"

SETTINGS="$HOME/.claude/settings.json"
BIN="$(pwd)/build/rollcall-send"

if [ "$1" != "remove" ]; then
  [ -x "$BIN" ] || { echo "build it first: ./build.sh"; exit 1; }
  mkdir -p "$HOME/.rollcall" && chmod 700 "$HOME/.rollcall"
  cp "$BIN" "$HOME/.rollcall/rollcall-send"
  chmod 700 "$HOME/.rollcall/rollcall-send"
fi

mkdir -p "$HOME/.claude"
[ -f "$SETTINGS" ] || echo '{}' > "$SETTINGS"

MODE="$1" /usr/bin/python3 - "$SETTINGS" <<'PY'
import json, os, shutil, sys

path = sys.argv[1]
remove = os.environ.get("MODE") == "remove"
settings = json.load(open(path))
hooks = settings.setdefault("hooks", {})

SEND = '"$HOME/.rollcall/rollcall-send"'
# Every event Roll Call listens to. "wait" means the hook blocks until you answer in
# the widget, so the permission prompt and the question card can send a decision back.
EVENTS = [
    ("SessionStart",      None,               "event", 5),
    ("UserPromptSubmit",  None,               "event", 5),
    ("PreToolUse",        None,               "event", 5),
    ("PreToolUse",        "AskUserQuestion",  "wait",  3600),
    ("PermissionRequest", None,               "wait",  3600),
    ("PostToolUse",       None,               "event", 5),
    ("PostToolUseFailure",None,               "event", 5),
    ("TaskCreated",       None,               "event", 5),
    ("TaskCompleted",     None,               "event", 5),
    ("Notification",      None,               "event", 5),
    ("Stop",              None,               "event", 5),
    ("SessionEnd",        None,               "event", 5),
]

# Drop any Roll Call entry already there, so re-running this never duplicates them.
for event in list(hooks):
    groups = []
    for group in hooks[event]:
        kept = [h for h in group.get("hooks", []) if "rollcall-send" not in h.get("command", "")]
        if kept:
            group["hooks"] = kept
            groups.append(group)
    if groups:
        hooks[event] = groups
    else:
        del hooks[event]

if not remove:
    for event, matcher, mode, timeout in EVENTS:
        group = {"hooks": [{"type": "command", "command": f"{SEND} {mode}", "timeout": timeout}]}
        if matcher:
            group["matcher"] = matcher
        hooks.setdefault(event, []).append(group)

if not hooks:
    settings.pop("hooks", None)

shutil.copyfile(path, path + ".bak")
with open(path, "w") as f:
    json.dump(settings, f, indent=2)
    f.write("\n")
print("removed Roll Call's hooks" if remove else f"registered Roll Call on {len(EVENTS)} hook events")
print(f"previous settings saved as {path}.bak")
PY

echo "restart any Claude Code session that is already open, so it picks up the hooks"
