import Foundation

/// Finds Claude Code sessions that were already running before Roll Call started.
///
/// Why: Roll Call normally learns about a session from its hook events. A session that is sitting
/// idle sends none, so after Roll Call (re)starts it stayed invisible until its next prompt.
///
/// 1. Claude Code keeps one small file per running session in `~/.claude/sessions/<pid>.json`.
/// 2. For each file whose process is still alive, read the session id, folder and busy/idle status.
/// 3. Ask `ps` for the terminal device, and walk up the parent processes to find the host app
///    (Terminal, VS Code, …) so the jump button knows where to go.
enum Running {
    struct Found {
        let id: String
        let cwd: String
        let tty: String
        let bundle: String
        let entry: String
        let busy: Bool
        let name: String?
    }

    static func scan(home: String = NSHomeDirectory()) -> [Found] {
        let dir = home + "/.claude/sessions"
        var out: [Found] = []
        for file in (try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [] where file.hasSuffix(".json") {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: dir + "/" + file)),
                  let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  let pid = (obj["pid"] as? NSNumber)?.int32Value, pid > 1,
                  let sid = obj["sessionId"] as? String,
                  (obj["kind"] as? String ?? "interactive") == "interactive",
                  kill(pid, 0) == 0,
                  let me = process(pid), me.command.lowercased().contains("claude") else { continue }

            // Walk up: claude -> shell -> login -> Terminal.app (or the VS Code helper).
            var bundle = ""
            var parent = me.ppid
            for _ in 0..<8 where parent > 1 && bundle.isEmpty {
                guard let p = process(parent) else { break }
                if let r = p.command.range(of: ".app/") {
                    let app = String(p.command[..<r.lowerBound]) + ".app"
                    bundle = Bundle(path: app)?.bundleIdentifier ?? ""
                }
                parent = p.ppid
            }

            let custom = (obj["nameSource"] as? String ?? "derived") != "derived" ? obj["name"] as? String : nil
            out.append(Found(id: sid, cwd: obj["cwd"] as? String ?? "", tty: me.tty, bundle: bundle,
                             entry: obj["entrypoint"] as? String ?? "",
                             busy: (obj["status"] as? String) == "busy", name: custom))
        }
        return out
    }

    private static func process(_ pid: Int32) -> (tty: String, ppid: Int32, command: String)? {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/bin/ps")
        task.arguments = ["-o", "tty=,ppid=,comm=", "-p", "\(pid)"]
        let pipe = Pipe()
        task.standardOutput = pipe
        task.standardError = FileHandle.nullDevice
        guard (try? task.run()) != nil else { return nil }
        let text = String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        task.waitUntilExit()
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
        guard parts.count == 3, let ppid = Int32(parts[1]) else { return nil }
        let tty = parts[0].hasPrefix("tty") ? String(parts[0]) : ""
        return (tty, ppid, String(parts[2]))
    }
}
