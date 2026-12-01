import AppKit
import Foundation

/// Brings the window that owns a session to the front.
///
/// 1. Apple Terminal / iTerm: find the tab by its tty and select it.
/// 2. VS Code family: open the session's folder in that app, which focuses its window.
/// 3. Anything else: activate the host app.
enum Jumper {
    static func jump(to s: SessionState) {
        let tty = s.tty
        let ttyOK = tty.range(of: "^ttys?[0-9]+$", options: .regularExpression) != nil

        if s.isVSCodeFamily {
            openFolder(s.cwd, bundle: s.bundle.isEmpty ? "com.microsoft.VSCode" : s.bundle)
            return
        }
        if ttyOK && (s.bundle == "com.apple.Terminal" || s.term == "Apple_Terminal") {
            runScript("""
            tell application "Terminal"
              repeat with w in windows
                repeat with t in tabs of w
                  if tty of t is "/dev/\(tty)" then
                    set selected of t to true
                    set index of w to 1
                    activate
                    return
                  end if
                end repeat
              end repeat
              activate
            end tell
            """)
            return
        }
        if ttyOK && (s.bundle == "com.googlecode.iterm2" || s.term == "iTerm.app") {
            runScript("""
            tell application "iTerm2"
              repeat with w in windows
                repeat with t in tabs of w
                  repeat with x in sessions of t
                    if tty of x is "/dev/\(tty)" then
                      select w
                      select t
                      select x
                      activate
                      return
                    end if
                  end repeat
                end repeat
              end repeat
              activate
            end tell
            """)
            return
        }
        if !s.bundle.isEmpty { activate(bundle: s.bundle) }
    }

    /// The shell line that reopens a past session. It has to run from the folder the session started in.
    static func resumeCommand(id: String, cwd: String) -> String? {
        guard id.range(of: "^[0-9a-fA-F-]{8,64}$", options: .regularExpression) != nil,
              !cwd.contains("\n"), !cwd.contains("\r") else { return nil }
        if cwd.isEmpty { return "claude --resume \(id)" }
        let quoted = "'" + cwd.replacingOccurrences(of: "'", with: "'\\''") + "'"
        return "cd \(quoted) && claude --resume \(id)"
    }

    /// The AppleScript that runs `command` in a new Terminal tab.
    ///
    /// 1. No Terminal window open: run it in a new window.
    /// 2. Otherwise press Cmd+T (needs the Accessibility permission) and check a tab really appeared.
    /// 3. If it did, run the command there. If not, fall back to a new window, so the command is
    ///    never typed into a tab that is already running something.
    static func resumeScript(_ command: String) -> String {
        let c = command.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        return """
        tell application "Terminal"
          activate
          set c to "\(c)"
          if (count of windows) is 0 then
            do script c
            return
          end if
          set w to front window
          set n to count of tabs of w
          try
            delay 0.25
            tell application "System Events"
              if frontmost of process "Terminal" is false then error "Terminal is not in front"
              keystroke "t" using command down
            end tell
            delay 0.4
            if (count of tabs of w) > n then
              do script c in selected tab of w
              return
            end if
          end try
          do script c
        end tell
        """
    }

    static func resume(id: String, cwd: String) {
        guard let command = resumeCommand(id: id, cwd: cwd) else { return }
        runScript(resumeScript(command))
    }

    private static func runScript(_ source: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            var err: NSDictionary?
            NSAppleScript(source: source)?.executeAndReturnError(&err)
            if let err = err { NSLog("RollCall jump failed: %@", err) }
        }
    }

    private static func openFolder(_ path: String, bundle: String) {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        if path.isEmpty {
            NSWorkspace.shared.openApplication(at: app, configuration: cfg)
        } else {
            NSWorkspace.shared.open([URL(fileURLWithPath: path)], withApplicationAt: app, configuration: cfg)
        }
    }

    private static func activate(bundle: String) {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundle) else { return }
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        NSWorkspace.shared.openApplication(at: app, configuration: cfg)
    }
}
