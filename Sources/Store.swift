import AppKit
import Foundation

// MARK: - Data

enum Phase { case working, idle, done, permission, question }
enum StepKind { case terminal, edit, read, search, web, agent, other }
enum StepState { case running, done, failed }

struct Step: Identifiable {
    let id: String
    var kind: StepKind
    var title: String
    var state: StepState
}

struct Todo: Identifiable {
    var id: String
    var content: String
    var status: String  // pending | in_progress | completed
}

struct PermissionPrompt {
    let conn: Int
    let tool: String
    let summary: String
}

struct QuestionItem: Identifiable {
    let id: Int
    let header: String
    let question: String
    let options: [String]
    let multi: Bool
}

struct QuestionPrompt {
    let conn: Int
    let items: [QuestionItem]
    let input: [String: Any]
}

struct SessionState: Identifiable {
    let id: String
    var colorIndex: Int
    var cwd = ""
    var customTitle: String?
    var prompt = ""
    var phase: Phase = .idle
    var status = "Ready"
    var note: String?            // short result line, e.g. "Allowed ✓"
    var steps: [Step] = []
    var todos: [Todo] = []
    var termCmd = ""
    var termOut = ""
    var tty = ""
    var bundle = ""
    var term = ""
    var entry = ""
    var permissions: [PermissionPrompt] = []
    var question: QuestionPrompt?

    var title: String {
        if let t = customTitle, !t.isEmpty { return t }
        let name = (cwd as NSString).lastPathComponent
        return name.isEmpty ? "Claude Code" : name
    }

    var needsAttention: Bool { phase == .permission || phase == .question }

    var isVSCodeFamily: Bool {
        let b = bundle.lowercased()
        return term == "vscode" || entry.contains("vscode") || b.contains("vscode")
            || b.contains("vscodium") || b.contains("cursor") || b.contains("windsurf")
    }

    var hostLabel: String { isVSCodeFamily ? "VS Code" : "Terminal" }

    /// (done, total, label, fraction). Fraction is nil when there is no plan to measure against.
    var progress: (count: String, label: String, fraction: Double?) {
        if !todos.isEmpty {
            let done = todos.filter { $0.status == "completed" }.count
            let current = todos.first { $0.status == "in_progress" }?.content
                ?? (done == todos.count ? "All done" : todos.first { $0.status != "completed" }?.content ?? "")
            return ("\(done)/\(todos.count)", current, Double(done) / Double(todos.count))
        }
        let n = steps.count
        let label = n == 1 ? "step" : "steps"
        return ("\(n)", label, phase == .done ? 1 : nil)
    }
}

// MARK: - Store

/// Holds every session the widget knows about and turns hook events into state.
/// Main thread only.
final class Store: ObservableObject {
    @Published var sessions: [SessionState] = []
    @Published var selected: String?
    @Published var collapsed = false
    @Published var soundOn = true
    @Published var searching = false

    /// Every past session, for the search view.
    let index = SessionIndex()
    var onSearch: (() -> Void)?

    var reply: ((Int, String) -> Void)?
    var onHide: (() -> Void)?
    var onHeight: ((CGFloat) -> Void)?
    var frontmostBundle: () -> String = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? "" }

    private var created = 0

    func session(_ id: String) -> SessionState? { sessions.first { $0.id == id } }

    // MARK: Events from hooks

    func handle(conn: Int, headers: [String: String], body: Data) {
        let wait = headers["mode"] == "wait"
        var consumed = false
        defer { if wait && !consumed { reply?(conn, "") } }

        guard let obj = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let sid = obj["session_id"] as? String,
              let event = obj["hook_event_name"] as? String else { return }

        if event == "SessionEnd" {
            remove(sid)
            return
        }

        // Events that are allowed to (re)create a card.
        let creates: Set<String> = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PermissionRequest"]
        var idx = sessions.firstIndex { $0.id == sid }
        if idx == nil {
            guard creates.contains(event) else { return }
            sessions.append(SessionState(id: sid, colorIndex: created))
            created += 1
            idx = sessions.count - 1
        }
        guard let i = idx else { return }

        var s = sessions[i]
        if let cwd = obj["cwd"] as? String, !cwd.isEmpty { s.cwd = cwd }
        if let t = obj["session_title"] as? String, !t.isEmpty { s.customTitle = t }
        for (key, path) in [("tty", \SessionState.tty), ("bundle", \SessionState.bundle),
                            ("term", \SessionState.term), ("entry", \SessionState.entry)] {
            if let v = headers[key], !v.isEmpty { s[keyPath: path] = v }
        }

        let tool = obj["tool_name"] as? String ?? ""
        let input = obj["tool_input"] as? [String: Any] ?? [:]
        let userIsThere = !s.bundle.isEmpty && frontmostBundle() == s.bundle
        var alert = false

        switch event {
        case "SessionStart":
            if s.steps.isEmpty { s.phase = .idle; s.status = "Ready" }

        case "UserPromptSubmit":
            s.prompt = obj["prompt"] as? String ?? ""
            s.phase = .working
            s.status = "Thinking…"
            s.note = nil
            s.steps = []

        case "PreToolUse":
            if tool == "AskUserQuestion" {
                alert = s.phase != .question
                s.phase = .question
                s.status = "asks a question"
                if wait && !userIsThere, let q = Self.questionPrompt(conn: conn, input: input) {
                    if let old = s.question { reply?(old.conn, "") }
                    s.question = q
                    consumed = true
                }
            } else if Self.planTools.contains(tool) {
                applyPlanTool(tool, input, &s)
            } else {
                let d = Self.describe(tool, input)
                let id = obj["tool_use_id"] as? String ?? UUID().uuidString
                s.steps.append(Step(id: id, kind: d.kind, title: d.title, state: .running))
                if s.steps.count > 60 { s.steps.removeFirst(s.steps.count - 60) }
                s.phase = .working
                s.status = d.doing
                s.note = nil
                if tool == "Bash" {
                    s.termCmd = input["command"] as? String ?? ""
                    s.termOut = ""
                }
            }

        case "PermissionRequest":
            if tool == "AskUserQuestion" {
                // Reached only when the question was left to the terminal / VS Code.
                s.phase = .question
                s.status = "asks a question"
            } else {
                alert = s.phase != .permission
                s.phase = .permission
                s.status = "needs permission"
                if wait && !userIsThere {
                    s.permissions.append(PermissionPrompt(conn: conn, tool: tool,
                                                          summary: Self.permissionSummary(tool, input)))
                    consumed = true
                }
            }

        case "PostToolUse", "PostToolUseFailure":
            let failed = event == "PostToolUseFailure"
            let id = obj["tool_use_id"] as? String
            if let k = s.steps.lastIndex(where: { id != nil ? $0.id == id : $0.state == .running }) {
                s.steps[k].state = failed ? .failed : .done
            }
            if tool == "Bash" {
                s.termOut = failed ? Self.tail(obj["error"] as? String ?? "failed")
                                   : Self.tail(Self.outputText(obj["tool_response"]))
            }
            if tool == "AskUserQuestion" { s.question = nil }
            if s.permissions.isEmpty && s.question == nil {
                s.phase = .working
                if s.status == "needs permission" || s.status == "asks a question" { s.status = "Working…" }
            }
            s.note = nil

        case "TaskCreated":
            if let id = Self.string(obj["task_id"]), !s.todos.contains(where: { $0.id == id }) {
                s.todos.append(Todo(id: id, content: obj["task_subject"] as? String ?? "Task", status: "pending"))
            }

        case "TaskCompleted":
            if let id = Self.string(obj["task_id"]), let k = s.todos.firstIndex(where: { $0.id == id }) {
                s.todos[k].status = "completed"
            }

        case "Notification":
            let type = obj["notification_type"] as? String ?? ""
            if type == "idle_prompt" && !s.needsAttention {
                s.phase = .done
                s.status = "Waiting for you"
            } else if type == "permission_prompt" && s.phase != .permission && s.phase != .question {
                s.phase = .permission
                s.status = "needs permission"
                alert = true
            }

        case "Stop":
            for k in s.steps.indices where s.steps[k].state == .running { s.steps[k].state = .done }
            for p in s.permissions { reply?(p.conn, "") }
            s.permissions = []
            s.phase = .done
            s.status = "Done · your turn"
            s.note = nil
            if soundOn { NSSound(named: "Pop")?.play() }

        default:
            break
        }

        sessions[i] = s
        if alert && soundOn { NSSound(named: "Glass")?.play() }
    }

    /// The hook holding a prompt went away (answered elsewhere, timed out, session killed).
    func connectionGone(_ conn: Int) {
        for i in sessions.indices {
            let before = sessions[i].permissions.count
            sessions[i].permissions.removeAll { $0.conn == conn }
            var changed = sessions[i].permissions.count != before
            if sessions[i].question?.conn == conn {
                sessions[i].question = nil
                changed = true
            }
            if changed && sessions[i].permissions.isEmpty && sessions[i].question == nil {
                sessions[i].phase = .working
                sessions[i].status = "Working…"
            }
        }
    }

    // MARK: Actions from the widget

    func decide(_ sid: String, allow: Bool) {
        guard let i = sessions.firstIndex(where: { $0.id == sid }), !sessions[i].permissions.isEmpty else { return }
        let p = sessions[i].permissions.removeFirst()
        var decision: [String: Any] = ["behavior": allow ? "allow" : "deny"]
        if !allow { decision["message"] = "Denied by the user from the Roll Call widget." }
        reply?(p.conn, Self.json(["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": decision]]))
        sessions[i].note = allow ? "Allowed ✓" : "Denied"
        if sessions[i].permissions.isEmpty {
            sessions[i].phase = .working
            sessions[i].status = allow ? "Working…" : "Permission denied"
        }
    }

    func answer(_ sid: String, selections: [Int: [String]]) {
        guard let i = sessions.firstIndex(where: { $0.id == sid }), let q = sessions[i].question else { return }
        var answers: [String: String] = [:]
        for item in q.items { answers[item.question] = (selections[item.id] ?? []).joined(separator: ", ") }
        var updated = q.input
        updated["answers"] = answers
        reply?(q.conn, Self.json(["hookSpecificOutput": [
            "hookEventName": "PreToolUse", "permissionDecision": "allow", "updatedInput": updated,
        ]]))
        let first = selections[q.items.first?.id ?? 0]?.first ?? ""
        sessions[i].question = nil
        sessions[i].note = "Using “\(first)”"
        sessions[i].phase = .working
        sessions[i].status = "Working…"
    }

    /// Hand the prompt back to the terminal / VS Code and bring that window forward.
    func handOff(_ sid: String) {
        guard let i = sessions.firstIndex(where: { $0.id == sid }) else { return }
        if !sessions[i].permissions.isEmpty {
            let p = sessions[i].permissions.removeFirst()
            reply?(p.conn, "")
        } else if let q = sessions[i].question {
            sessions[i].question = nil
            reply?(q.conn, "")
        }
        Jumper.jump(to: sessions[i])
    }

    func jump(_ sid: String) {
        if let s = session(sid) { Jumper.jump(to: s) }
    }

    /// Add cards for sessions that were already running before Roll Call started.
    func restore(_ found: [Running.Found]) {
        for f in found where session(f.id) == nil {
            var s = SessionState(id: f.id, colorIndex: created)
            created += 1
            s.cwd = f.cwd
            s.customTitle = f.name
            s.tty = f.tty
            s.bundle = f.bundle
            s.entry = f.entry
            s.phase = f.busy ? .working : .idle
            s.status = f.busy ? "Working…" : "Ready"
            sessions.append(s)
        }
    }

    func openSearch() {
        collapsed = false
        searching = true
        onSearch?()
    }

    /// A search result was picked: go to its tab if it is running, otherwise resume it in a new one.
    func open(_ e: SessionEntry) {
        searching = false
        if let live = session(e.id) {
            Jumper.jump(to: live)
        } else {
            Jumper.resume(id: e.id, cwd: e.cwd)
        }
    }

    /// Cross a session off the list. This never stops the session itself.
    func remove(_ sid: String) {
        guard let i = sessions.firstIndex(where: { $0.id == sid }) else { return }
        for p in sessions[i].permissions { reply?(p.conn, "") }
        if let q = sessions[i].question { reply?(q.conn, "") }
        sessions.remove(at: i)
        if selected == sid { selected = nil }
    }

    // MARK: Plan (todo / task) tools

    static let planTools: Set<String> = ["TodoWrite", "TaskCreate", "TaskUpdate", "TaskList", "TaskGet"]

    private func applyPlanTool(_ tool: String, _ input: [String: Any], _ s: inout SessionState) {
        if tool == "TodoWrite", let list = input["todos"] as? [[String: Any]] {
            s.todos = list.enumerated().map { n, t in
                Todo(id: "\(n)", content: t["content"] as? String ?? "", status: t["status"] as? String ?? "pending")
            }
        } else if tool == "TaskUpdate", let id = Self.string(input["taskId"] ?? input["task_id"] ?? input["id"]),
                  let k = s.todos.firstIndex(where: { $0.id == id }) {
            if let st = input["status"] as? String {
                if st == "deleted" { s.todos.remove(at: k) } else { s.todos[k].status = st }
            }
            if let subject = input["subject"] as? String, s.todos.indices.contains(k) { s.todos[k].content = subject }
        }
    }

    // MARK: Describing tool calls

    static func describe(_ tool: String, _ input: [String: Any]) -> (kind: StepKind, title: String, doing: String) {
        func file() -> String {
            let p = input["file_path"] as? String ?? input["notebook_path"] as? String ?? input["path"] as? String ?? ""
            return p.isEmpty ? "file" : (p as NSString).lastPathComponent
        }
        switch tool {
        case "Bash":
            let cmd = oneLine(input["command"] as? String ?? "", 60)
            let d = input["description"] as? String ?? ""
            return (.terminal, d.isEmpty ? cmd : d, d.isEmpty ? "Running \(cmd)" : d)
        case "Read": return (.read, "Read \(file())", "Reading \(file())")
        case "Edit", "MultiEdit", "NotebookEdit": return (.edit, "Edit \(file())", "Editing \(file())")
        case "Write": return (.edit, "Write \(file())", "Writing \(file())")
        case "Grep", "Glob":
            let pat = oneLine(input["pattern"] as? String ?? "", 40)
            return (.search, "Search \(pat)", "Searching \(pat)")
        case "WebFetch":
            let host = URL(string: input["url"] as? String ?? "")?.host ?? "page"
            return (.web, "Fetch \(host)", "Fetching \(host)")
        case "WebSearch":
            let q = oneLine(input["query"] as? String ?? "", 40)
            return (.web, "Web search \(q)", "Searching the web")
        case "Agent", "Task":
            let d = oneLine(input["description"] as? String ?? "subagent", 40)
            return (.agent, "Agent: \(d)", "Running agent: \(d)")
        default:
            var name = tool
            if tool.hasPrefix("mcp__") {
                let parts = tool.dropFirst(5).components(separatedBy: "__")
                name = parts.count >= 2 ? "\(parts[parts.count - 2]) · \(parts[parts.count - 1])" : String(tool.dropFirst(5))
            }
            return (.other, name, "Using \(name)")
        }
    }

    static func permissionSummary(_ tool: String, _ input: [String: Any]) -> String {
        var text: String
        switch tool {
        case "Bash": text = "Bash: " + (input["command"] as? String ?? "")
        case "Edit", "MultiEdit", "Write", "NotebookEdit", "Read":
            text = "\(tool): " + (input["file_path"] as? String ?? input["notebook_path"] as? String ?? "")
        case "WebFetch": text = "WebFetch: " + (input["url"] as? String ?? "")
        default: text = "\(tool): " + json(input)
        }
        if text.count > 600 {
            let extra = text.count - 600
            text = String(text.prefix(600)) + "… (+\(extra) more characters, open the session to read it all)"
        }
        return text
    }

    static func questionPrompt(conn: Int, input: [String: Any]) -> QuestionPrompt? {
        guard let list = input["questions"] as? [[String: Any]], !list.isEmpty else { return nil }
        var items: [QuestionItem] = []
        for (n, q) in list.enumerated() {
            let options = (q["options"] as? [[String: Any]] ?? []).compactMap { $0["label"] as? String }
            guard let text = q["question"] as? String, !options.isEmpty else { return nil }
            items.append(QuestionItem(id: n, header: q["header"] as? String ?? "", question: text,
                                      options: options, multi: q["multiSelect"] as? Bool ?? false))
        }
        return QuestionPrompt(conn: conn, items: items, input: input)
    }

    // MARK: Small helpers

    static func string(_ v: Any?) -> String? {
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return nil
    }

    static func oneLine(_ s: String, _ max: Int) -> String {
        let line = s.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? ""
        return line.count > max ? String(line.prefix(max)) + "…" : line
    }

    static func outputText(_ v: Any?) -> String {
        if let s = v as? String { return s }
        if let d = v as? [String: Any] {
            let out = d["stdout"] as? String ?? ""
            let err = d["stderr"] as? String ?? ""
            return out.isEmpty ? err : out
        }
        return ""
    }

    static func tail(_ s: String, lines: Int = 3) -> String {
        let all = s.split(separator: "\n", omittingEmptySubsequences: true)
        return all.suffix(lines).map { $0.count > 90 ? String($0.prefix(90)) + "…" : String($0) }.joined(separator: "\n")
    }

    static func json(_ obj: Any) -> String {
        guard JSONSerialization.isValidJSONObject(obj),
              let d = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]) else { return "{}" }
        return String(decoding: d, as: UTF8.self)
    }
}
