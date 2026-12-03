# Roll Call

A floating widget for macOS that shows every Claude Code session you have running, in one place.

Each session gets a card: what it is working on, how far through its to-do list it is, and the
command it is running right now. When a session needs you (a permission prompt, or a question)
its card lights up and you can answer **from the widget**, without hunting for the right terminal
tab.

![The widget listing four sessions](preview/list.png)

| | |
|---|---|
| ![A session's detail view](preview/detail.png) | ![A permission prompt answered in place](preview/permission.png) |

## Install

You need a Mac with Apple Silicon, macOS 14 or later, and Claude Code.

```sh
git clone https://github.com/a-j-i-n-k-y-a/Roll-Call.git
cd Roll-Call
./install.sh
```

That one command builds the app, connects it to Claude Code, and starts it. It takes about a
minute, never asks for your password, and ends with `Roll Call is installed and running.`

Two things to do afterwards:

1. **Restart any Claude Code session that was already open.** A session only connects to Roll
   Call when it starts.
2. **Keep the `Roll-Call` folder.** The app runs from it. If you move the folder, run
   `./install.sh` again.

If the installer says Apple's command line tools are missing, run `xcode-select --install`, finish
the window that opens, and run `./install.sh` again.

## Use

The widget sits at the top right of your screen and starts by itself when you log in.

| You want to | Do this |
|---|---|
| See what a session is doing | Read its card: status, to-do progress, current step |
| See a session's steps and its last command | Click the card. The back arrow returns to the list |
| Answer a permission prompt | Click **Allow** or **Deny** on the card that lights up |
| Answer a question | Pick an option on the card, then **Send** |
| Answer in the terminal instead | Click **In Terminal** on a permission prompt, or **Type in Terminal** on a question |
| Go to a session's terminal tab | Click the jump button (the arrow in a square) |
| Take a card off the list | Click `✕` on the card, then **Close**. The session keeps running |
| Show or hide the widget | Press `⌃⇧R` (Control + Shift + R) |
| Mute the sounds, or fold the list away | The speaker and arrow buttons in the header |
| Quit | Menu bar icon (three people) → **Quit Roll Call** |

If you are already looking at a session's terminal when it asks something, the prompt stays in
the terminal as usual. Roll Call only takes over prompts from sessions you are not looking at.

## The one permission macOS asks for

The first time you click the **jump button**, macOS asks whether Roll Call may control Terminal
(or iTerm). Click **Allow**. That is the only permission Roll Call needs, and you should be asked
**once**.

Why once: macOS remembers a permission against an app's signature. `install.sh` creates a signing
certificate that lives only on your Mac (in `~/.rollcall/`) and signs every build with it, so
macOS sees the same app after each update. It is not an Apple developer certificate and costs
nothing.

If macOS keeps asking, or the jump button does nothing:

1. Run `./install.sh check`. If the line about a fixed identity says `MISSING`, run the command
   shown next to it.
2. Make sure there is only one copy of the app. A second `RollCall.app` somewhere else (for
   example in `~/Applications`) has a different signature and makes macOS ask again. Delete it.
3. If you clicked **Don't Allow** by mistake, open System Settings → Privacy & Security →
   Automation → Roll Call and turn Terminal on.

## Check, update, uninstall

```sh
./install.sh check     # says which parts are in place; changes nothing
git pull && ./install.sh   # update to the latest version
./install.sh remove    # undo everything, then you can delete the folder
```

Removing takes Roll Call's entries out of `~/.claude/settings.json` (the file as it was before is
saved next to it as `settings.json.bak`), stops it starting at login, and deletes `~/.rollcall`.

## For AI agents

If you are an agent installing or changing Roll Call for someone, read [AGENTS.md](AGENTS.md).
It has the exact commands, what success looks like, and the steps only the person can do.

## How it works

1. Claude Code runs a **hook** (a command of your choice) on everything it does: a session
   starting, a prompt you typed, a tool about to run, a permission request.
2. Each hook runs `rollcall-send`, a tiny C program that forwards the event to a Unix socket (a
   file two programs on the same Mac can talk through) at `~/.rollcall/sock`.
3. The app listens on that socket and turns the stream of events into the session cards.
4. For a permission prompt or a question, the hook **holds the connection open**. When you click
   Allow, Deny, or an answer, the decision travels back down that same connection and Claude Code
   acts on it.

**Nothing leaves your Mac.** There is no network code, no server and no account. The socket is
readable only by you.

**It cannot block your sessions.** If the app is not running, `rollcall-send` exits silently and
Claude Code behaves exactly as if no hook were installed.

## What the installer changes on your Mac

| Where | What |
|---|---|
| `build/` in this folder | The app and the hook program |
| `~/.rollcall/` | The hook program, the socket, and the signing certificate in its own keychain |
| `~/.claude/settings.json` | Roll Call's hook entries, added next to any hooks you already have |
| `~/Library/LaunchAgents/local.rollcall.widget.plist` | Starts the app at login and restarts it if it crashes |

## Layout

| Path | What it is |
|---|---|
| `Sources/main.swift` | App entry point, the floating panel, the menu-bar item |
| `Sources/Server.swift` | The Unix socket the hooks talk to |
| `Sources/Store.swift` | Turns hook events into session cards |
| `Sources/Views.swift` | The cards, the detail view, the prompt and question UI |
| `Sources/Running.swift` | Finds sessions that were already running when the app started |
| `Sources/Jumper.swift` | Brings a session's terminal tab to the front |
| `Sources/HotKeys.swift` | The show / hide keyboard shortcut |
| `Sources/Snapshot.swift` | Renders the demo states used for the screenshots above |
| `hook/rollcall-send.c` | The hook-side sender |
| `install.sh` | Runs the three scripts below in order, then checks the result |
| `build.sh` | Builds and signs the app |
| `install-hooks.sh` | Registers the hooks in `~/.claude/settings.json` |
| `install-background.sh` | Starts the app at login |
| `setup-signing.sh` | Creates the local signing certificate, once |

## Development

No package manager, no Xcode project, no dependencies: only Apple's Swift and C compilers.

```sh
./build.sh                                    # rebuild (restarts the background copy if installed)
build/RollCall.app/Contents/MacOS/RollCall --running      # list sessions it would pick up
build/RollCall.app/Contents/MacOS/RollCall --selftest     # print what each button sends back
build/RollCall.app/Contents/MacOS/RollCall --snapshot list out.png   # one demo state to a PNG
kill -USR1 $(pgrep -x RollCall)               # dump live state to ~/.rollcall/state.txt
```

Snapshot states are `list`, `detail`, `permission` and `question`. Their sessions are invented and
never read your real ones, so the screenshots in this README can be regenerated without showing
anyone's work.
