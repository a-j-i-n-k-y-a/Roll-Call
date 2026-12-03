# Roll Call: instructions for AI agents

Roll Call is a macOS widget that lists the user's running Claude Code sessions and lets them
answer permission prompts and questions from one place. This file is for an agent asked to
install it, check it, remove it, or change its code.

## Installing it for someone

Run these from a terminal. Nothing here needs sudo, a password, or an answer typed at a prompt.

```sh
git clone https://github.com/a-j-i-n-k-y-a/Roll-Call.git
cd Roll-Call
./install.sh
```

| Outcome | How you can tell |
|---|---|
| Success | Exit code 0, last lines include `Roll Call is installed and running.` |
| Cannot install on this Mac | Exit code 1, a line starting `CANNOT INSTALL:` followed by a `Fix:` line |
| Partly installed | Exit code 1, one or more lines starting `MISSING`, each with the command that fixes it |

It needs macOS 14 or later, Apple Silicon, and Apple's command line tools. If the tools are
missing, the fix is `xcode-select --install`, which opens a window **the user must click
through**. Wait for them, then run `./install.sh` again.

Running `./install.sh` a second time is safe. It rebuilds, replaces its own hook entries without
duplicating them, and restarts the app.

## Checking it

```sh
./install.sh check
```

Prints one line per part (`ok` or `MISSING`) and changes nothing. Exit code 0 means every part is
in place.

## What only the user can do

Tell the user about these. Do not try to do them yourself.

1. **Restart their open Claude Code sessions.** A session loads its hooks when it starts, so
   sessions that were already open (including the one you are running in) do not appear in the
   widget until restarted.
2. **Click Allow on one macOS dialog.** The first time they click a card's jump button, macOS asks
   whether Roll Call may control Terminal or iTerm. It is asked once. If it keeps coming back, see
   "The one permission macOS asks for" in the README.

## What the installer changes

| Where | What |
|---|---|
| `build/` in the repo | The app and the hook program |
| `~/.rollcall/` | Hook program, socket, signing certificate in its own keychain |
| `~/.claude/settings.json` | Adds Roll Call's hook entries; the file as it was is saved as `settings.json.bak` |
| `~/Library/LaunchAgents/local.rollcall.widget.plist` | Starts the app at login |

Rules while installing:

- Do not edit `~/.claude/settings.json` by hand. `./install-hooks.sh` adds the entries and
  `./install-hooks.sh remove` takes them out, leaving the user's other hooks alone.
- Do not move or delete the repo folder after installing. The app runs from `build/` inside it.
  If it has moved, run `./install.sh` again from the new place.
- Do not copy `RollCall.app` anywhere else. Two copies with different signatures make macOS ask
  for permission again.

## Removing it

```sh
./install.sh remove
```

Takes out the hooks, stops it starting at login, quits the app, and deletes `~/.rollcall`.

## Changing the code

- Swift sources are in `Sources/`, the hook program is `hook/rollcall-send.c`. The README's
  Layout table says what each file does. There are no dependencies and no package manager.
- Rebuild with `./build.sh`. It restarts the running app if it is installed.
- `build/RollCall.app/Contents/MacOS/RollCall --selftest` prints exactly what the widget would
  send back to Claude Code for each button. Run it after touching `Store.swift`.
- `build/RollCall.app/Contents/MacOS/RollCall --snapshot <list|detail|permission|question> out.png`
  renders the widget with invented sessions. Look at the image after touching `Views.swift`.
- Screenshots and demo data must only use the invented sessions in `Sources/Snapshot.swift`.
  Never capture the live widget: it shows the user's real folder names and commands.
- The hook must fail open. If the app is not running, `rollcall-send` exits 0 with no output so
  Claude Code carries on as normal. Keep it that way.
