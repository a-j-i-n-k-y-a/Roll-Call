import AppKit
import SwiftUI

/// Renders the widget with made-up sessions to a PNG (`RollCall --snapshot list|permission|question|detail|search|palette out.png`).
/// Only used to check the look of the UI; it never touches real sessions.
enum Snapshot {
    static func demoStore(_ state: String) -> Store {
        let store = Store()
        store.soundOn = false
        store.frontmostBundle = { "" }

        func feed(_ sid: String, _ event: String, _ extra: [String: Any] = [:], wait: Bool = false, conn: Int = 0) {
            var obj: [String: Any] = ["session_id": sid, "hook_event_name": event, "cwd": "/Users/demo/\(sid)"]
            extra.forEach { obj[$0] = $1 }
            let body = try! JSONSerialization.data(withJSONObject: obj)
            store.handle(conn: conn, headers: ["mode": wait ? "wait" : "event", "bundle": "com.apple.Terminal",
                                               "tty": "ttys001"], body: body)
        }
        func todos(_ done: Int, _ total: Int, _ current: String) -> [String: Any] {
            let list: [[String: Any]] = (0..<total).map { n in
                ["content": n == done ? current : "Step \(n + 1)",
                 "status": n < done ? "completed" : (n == done ? "in_progress" : "pending")]
            }
            return ["tool_name": "TodoWrite", "tool_input": ["todos": list]]
        }
        func bash(_ id: String, _ cmd: String, _ desc: String) -> [String: Any] {
            ["tool_name": "Bash", "tool_use_id": id, "tool_input": ["command": cmd, "description": desc]]
        }

        feed("inbox-module", "UserPromptSubmit", ["prompt": "Fix the missing inbox notification"])
        feed("inbox-module", "PreToolUse", todos(4, 7, "Running tests"))
        feed("inbox-module", "PreToolUse", ["tool_name": "Read", "tool_use_id": "a1", "tool_input": ["file_path": "/x/notify.py"]])
        feed("inbox-module", "PostToolUse", ["tool_name": "Read", "tool_use_id": "a1"])
        feed("inbox-module", "PreToolUse", ["tool_name": "Edit", "tool_use_id": "a2", "tool_input": ["file_path": "/x/inbox_service.py"]])
        feed("inbox-module", "PostToolUse", ["tool_name": "Edit", "tool_use_id": "a2"])
        feed("inbox-module", "PreToolUse", bash("a3", "pytest tests/inbox -q", "Running inbox tests"))

        feed("helm-charts", "UserPromptSubmit", ["prompt": "Review the chart values"])
        feed("helm-charts", "PreToolUse", todos(2, 5, "Reading values.yaml"))
        feed("helm-charts", "PreToolUse", ["tool_name": "Read", "tool_use_id": "b1", "tool_input": ["file_path": "/x/values.yaml"]])

        feed("siem-logs", "UserPromptSubmit", ["prompt": "Check the log shipping config"])
        feed("siem-logs", "PreToolUse", todos(4, 6, "Checking the forwarder"))
        feed("siem-logs", "PreToolUse", bash("c1", "kubectl get pods -n logging", "Listing logging pods"))

        feed("learning-notes", "UserPromptSubmit", ["prompt": "Draft the TLS note"])
        feed("learning-notes", "PreToolUse", todos(3, 5, "Writing the draft"))
        feed("learning-notes", "PreToolUse", ["tool_name": "Write", "tool_use_id": "d1", "tool_input": ["file_path": "/x/tls.md"]])

        switch state {
        case "permission":
            feed("siem-logs", "PermissionRequest",
                 ["tool_name": "Bash", "tool_input": ["command": "kubectl get pods -n logging"]], wait: true, conn: 1)
        case "question":
            feed("helm-charts", "PreToolUse", ["tool_name": "AskUserQuestion", "tool_input": ["questions": [[
                "header": "Scope", "question": "Which environment should I review?", "multiSelect": false,
                "options": [["label": "Staging only"], ["label": "Production only"], ["label": "Both"]],
            ]]]], wait: true, conn: 2)
        case "detail":
            store.selected = "inbox-module"
        case "search", "palette":
            store.index.frozen = true
            store.index.entries = [
                ("inbox-module", "Fix the missing inbox notification", "/Users/demo/inbox-module", "Fix the missing inbox notification"),
                ("s2", "Helm chart values review", "/Users/demo/helm-charts", "Review the chart values before the release"),
                ("s3", "SIEM log forwarder setup", "/Users/demo/siem-logs", "Check the log shipping config"),
            ].map { SessionEntry(id: $0.0, title: $0.1, cwd: $0.2, lastUsed: Date(timeIntervalSince1970: 1_796_000_000),
                                 prompts: [$0.3], head: ($0.1 + " " + $0.2).lowercased(), body: $0.3.lowercased()) }
            store.searching = state == "search"
        default:
            break
        }
        return store
    }

    /// Prints the exact text the widget would hand back to Claude Code for each button.
    static func selfTest() {
        for (state, sid) in [("permission", "siem-logs"), ("question", "helm-charts")] {
            for choice in ["yes", "no", "handoff"] {
                let store = demoStore(state)
                store.reply = { _, text in print("\(state)/\(choice): \(text.isEmpty ? "<no output, normal prompt is used>" : text)") }
                if choice == "handoff" {
                    if let i = store.sessions.firstIndex(where: { $0.id == sid }) { store.sessions[i].bundle = "none.such.app" }
                    store.handOff(sid)
                } else if state == "permission" {
                    store.decide(sid, allow: choice == "yes")
                } else if choice == "yes" {
                    store.answer(sid, selections: [0: ["Staging only"]])
                }
            }
        }
    }

    static func render(state: String, to path: String) {
        let store = demoStore(state)
        let view: AnyView = state == "palette"
            ? AnyView(PaletteView(store: store, index: store.index, close: {})
                .frame(width: Palette.size.width, height: 330).background(Color(hex: 0x3A3A40)))
            : AnyView(RootView(store: store).frame(width: Theme.width).padding(20).background(Color(hex: 0x0E0E10)))
        let host = NSHostingView(rootView: view)
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return }
        host.cacheDisplay(in: host.bounds, to: rep)
        if let png = rep.representation(using: .png, properties: [:]) {
            try? png.write(to: URL(fileURLWithPath: path))
        }
    }
}
