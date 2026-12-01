# Roll Call

A floating widget for macOS that shows every Claude Code session you have running, in one place.

Each session gets a card: what it is working on, how far through its to-do list it is, and the
command it is running right now. When a session needs you — a permission prompt, or a question —
its card lights up and you can answer **from the widget**, without hunting for the right terminal
tab. A jump button takes you to that tab when you do want to be there.

![The widget listing four sessions](preview/list.png)

| | |
|---|---|
| ![A session's detail view](preview/detail.png) | ![A permission prompt answered in place](preview/permission.png) |

## How it works

1. Claude Code fires a **hook** on everything it does — a session starting, a prompt you typed,
   a tool about to run, a permission request.
2. Each hook runs `rollcall-send`, a tiny C program that forwards the event to a Unix socket at
   `~/.rollcall/sock`.
3. The app listens on that socket and turns the stream of events into the session cards.
4. For a permission prompt or a question, the hook **holds the connection open**. When you click
   Allow, Deny, or an answer, the decision travels back down that same connection and Claude Code
   acts on it.

Nothing leaves your machine: no network, no server, no account. The socket is a file in your
home directory, readable only by you.

If the app is not running, `rollcall-send` exits silently and Claude Code behaves exactly as if
no hook were installed. Roll Call can never block your sessions.

## Requirements

- macOS 14 or later, Apple Silicon
- Xcode Command Line Tools (for `swiftc` and `clang`) — `xcode-select --install`
- Claude Code

No package manager, no Xcode project, no dependencies.

## Setup

```sh
git clone https://github.com/a-j-i-n-k-y-a/Roll-Call.git
cd Roll-Call
./build.sh              # builds build/RollCall.app and build/rollcall-send
./install-hooks.sh      # points Claude Code at it
open build/RollCall.app
```

Then start a Claude Code session. Its card appears in the widget.

**Restart any Claude Code session that was already open** — a running session does not pick up
new hooks.

### Make it start at login

```sh
./install-background.sh
```

macOS then starts Roll Call at login and restarts it if it ever crashes. "Quit Roll Call" in the
menu bar still quits it for the rest of the session.

### Permissions macOS will ask for

The first time you use the **jump** button, macOS asks to let Roll Call control Terminal (or
iTerm, or VS Code). That is System Settings → Privacy & Security → Automation. Allow it, or the
jump button does nothing. Nothing else in the app needs a permission.

`build.sh` creates a self-signed certificate in its own keychain at `~/.rollcall/` and signs
every build with it. That is only so macOS recognises each rebuild as the same app and keeps the
permission you granted — an unsigned build gets a new identity every time and would ask again on
every rebuild. It is not a developer certificate and costs nothing.

## Using it

| | |
|---|---|
| `⌃⇧R` | show / hide the widget |
| `⌃⇧Space` | search every past session |
| jump button | bring that session's terminal tab to the front |
| `✕` on a card | drop the card (the session keeps running) |

Search reads the transcripts under `~/.claude/projects` and your prompt history, so you can find
a session from weeks ago by what you asked it, and resume it in a new tab.

## Uninstalling

```sh
./install-hooks.sh remove        # unhook Claude Code
./install-background.sh remove   # stop starting at login
rm -rf ~/.rollcall               # socket, binary, signing keychain, search index
```

Your previous `~/.claude/settings.json` is kept as `settings.json.bak` each time the hook
installer runs.

## Layout

| Path | What it is |
|---|---|
| `Sources/main.swift` | App entry point, the floating panel, the menu-bar item |
| `Sources/Server.swift` | The Unix socket the hooks talk to |
| `Sources/Store.swift` | Turns hook events into session cards |
| `Sources/Views.swift` | The cards, the detail view, the prompt and question UI |
| `Sources/Palette.swift` | The search window and its global shortcuts |
| `Sources/Index.swift` | Searchable index of past sessions, built from `~/.claude/projects` |
| `Sources/Running.swift` | Finds sessions that were already running when the app started |
| `Sources/Jumper.swift` | Brings a session's terminal tab to the front |
| `Sources/Snapshot.swift` | Renders the demo states used for the screenshots above |
| `hook/rollcall-send.c` | The hook-side sender |
| `build.sh` | Builds and signs the app |
| `install-hooks.sh` | Registers the hooks in `~/.claude/settings.json` |
| `install-background.sh` | Starts the app at login via a LaunchAgent |
| `setup-signing.sh` | Creates the local signing certificate, once |

## Development

```sh
./build.sh                                    # rebuild (restarts the background copy if installed)
build/RollCall.app/Contents/MacOS/RollCall --running      # list sessions it would pick up
build/RollCall.app/Contents/MacOS/RollCall --search "tls" # what search would return
build/RollCall.app/Contents/MacOS/RollCall --selftest     # render every demo state
build/RollCall.app/Contents/MacOS/RollCall --snapshot list out.png   # one demo state to a PNG
kill -USR1 $(pgrep -x RollCall)               # dump live state to ~/.rollcall/state.txt
```

The snapshot states are invented — they never read your real sessions — so the screenshots in
this README can be regenerated without leaking anything.
