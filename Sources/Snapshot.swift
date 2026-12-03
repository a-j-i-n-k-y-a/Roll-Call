import AppKit
import SwiftUI

/// Renders the widget with made-up sessions to a PNG (`RollCall --snapshot list|permission|question|detail out.png`).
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

        feed("api-server", "UserPromptSubmit", ["prompt": "Fix the failing login test"])
        feed("api-server", "PreToolUse", todos(4, 7, "Running tests"))
        feed("api-server", "PreToolUse", ["tool_name": "Read", "tool_use_id": "a1", "tool_input": ["file_path": "/x/auth.py"]])
        feed("api-server", "PostToolUse", ["tool_name": "Read", "tool_use_id": "a1"])
        feed("api-server", "PreToolUse", ["tool_name": "Edit", "tool_use_id": "a2", "tool_input": ["file_path": "/x/login_service.py"]])
        feed("api-server", "PostToolUse", ["tool_name": "Edit", "tool_use_id": "a2"])
        feed("api-server", "PreToolUse", bash("a3", "pytest tests/auth -q", "Running auth tests"))

        feed("web-app", "UserPromptSubmit", ["prompt": "Review the settings page"])
        feed("web-app", "PreToolUse", todos(2, 5, "Reading settings.tsx"))
        feed("web-app", "PreToolUse", ["tool_name": "Read", "tool_use_id": "b1", "tool_input": ["file_path": "/x/settings.tsx"]])

        feed("deploy-scripts", "UserPromptSubmit", ["prompt": "Check the deploy script"])
        feed("deploy-scripts", "PreToolUse", todos(4, 6, "Checking the dry run"))
        feed("deploy-scripts", "PreToolUse", bash("c1", "./deploy.sh --dry-run", "Dry run of the deploy"))

        feed("docs-site", "UserPromptSubmit", ["prompt": "Draft the setup guide"])
        feed("docs-site", "PreToolUse", todos(3, 5, "Writing the draft"))
        feed("docs-site", "PreToolUse", ["tool_name": "Write", "tool_use_id": "d1", "tool_input": ["file_path": "/x/setup.md"]])

        switch state {
        case "permission":
            feed("deploy-scripts", "PermissionRequest",
                 ["tool_name": "Bash", "tool_input": ["command": "./deploy.sh --dry-run"]], wait: true, conn: 1)
        case "question":
            feed("web-app", "PreToolUse", ["tool_name": "AskUserQuestion", "tool_input": ["questions": [[
                "header": "Scope", "question": "Which pages should I review?", "multiSelect": false,
                "options": [["label": "Settings only"], ["label": "Profile only"], ["label": "Both"]],
            ]]]], wait: true, conn: 2)
        case "detail":
            store.selected = "api-server"
        default:
            break
        }
        return store
    }

    /// Prints the exact text the widget would hand back to Claude Code for each button.
    static func selfTest() {
        for (state, sid) in [("permission", "deploy-scripts"), ("question", "web-app")] {
            for choice in ["yes", "no", "handoff"] {
                let store = demoStore(state)
                store.reply = { _, text in print("\(state)/\(choice): \(text.isEmpty ? "<no output, normal prompt is used>" : text)") }
                if choice == "handoff" {
                    if let i = store.sessions.firstIndex(where: { $0.id == sid }) { store.sessions[i].bundle = "none.such.app" }
                    store.handOff(sid)
                } else if state == "permission" {
                    store.decide(sid, allow: choice == "yes")
                } else if choice == "yes" {
                    store.answer(sid, selections: [0: ["Settings only"]])
                }
            }
        }
    }

    static func render(state: String, to path: String) {
        let store = demoStore(state)
        let view = RootView(store: store).frame(width: Theme.width).padding(20).background(Color(hex: 0x0E0E10))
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
