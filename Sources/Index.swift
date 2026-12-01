import Foundation

/// One past Claude Code session, as shown in search results.
struct SessionEntry: Identifiable {
    let id: String
    var title: String
    var cwd: String          // the folder the session is filed under; `claude --resume` must run from here
    var lastUsed: Date
    var prompts: [String]
    var head = ""            // lowercased title + folder, searched first
    var body = ""            // lowercased prompts

    var folder: String { (cwd as NSString).lastPathComponent }
}

struct SearchHit: Identifiable {
    let entry: SessionEntry
    let snippet: String
    var id: String { entry.id }
}

/// Searchable list of every session under ~/.claude/projects.
///
/// 1. `~/.claude/history.jsonl` gives every prompt you typed, tagged with its session id.
/// 2. Each transcript gives the session's title and the folder it started in. Transcripts are
///    large, so only their first and last megabyte are read, and the result is cached in
///    `~/.rollcall/session-index.json` until the file changes.
/// 3. `search` matches words against title, folder and prompts. It never opens a transcript.
final class SessionIndex: ObservableObject {
    @Published var entries: [SessionEntry] = []
    @Published var loading = false
    var frozen = false       // snapshots use made-up entries and must not read real sessions

    func refresh() {
        guard !frozen, !loading else { return }
        loading = true
        DispatchQueue.global(qos: .userInitiated).async {
            let built = Self.build()
            DispatchQueue.main.async {
                self.entries = built
                self.loading = false
            }
        }
    }

    func search(_ query: String, limit: Int = 40) -> [SearchHit] {
        let tokens = query.lowercased().split(whereSeparator: { $0 == " " || $0 == "\t" }).map(String.init)
        if tokens.isEmpty {
            return entries.prefix(limit).map { SearchHit(entry: $0, snippet: $0.prompts.first ?? "") }
        }
        var strong: [SearchHit] = []   // every word is in the title or folder
        var weak: [SearchHit] = []     // some words only appear in a prompt
        for e in entries {
            if tokens.allSatisfy({ e.head.contains($0) }) {
                strong.append(SearchHit(entry: e, snippet: e.prompts.first ?? ""))
            } else if tokens.allSatisfy({ e.head.contains($0) || e.body.contains($0) }) {
                let hit = e.prompts.first { p in let l = p.lowercased(); return tokens.contains { l.contains($0) } }
                weak.append(SearchHit(entry: e, snippet: hit ?? e.prompts.first ?? ""))
            }
        }
        return Array((strong + weak).prefix(limit))   // entries are already newest first
    }

    // MARK: Building

    private struct Row: Codable {
        var mtime: Double
        var size: Int
        var title: String?
        var cwd: String?
        var lastPrompt: String?
    }

    private struct History {
        var prompts: [String] = []
        var projects: [String] = []
        var last: Double = 0
    }

    static func build(home: String = NSHomeDirectory()) -> [SessionEntry] {
        let fm = FileManager.default
        let root = home + "/.claude/projects"
        let cachePath = home + "/.rollcall/session-index.json"
        let old = (try? Data(contentsOf: URL(fileURLWithPath: cachePath)))
            .flatMap { try? JSONDecoder().decode([String: Row].self, from: $0) } ?? [:]
        var cache: [String: Row] = [:]
        let history = readHistory(home + "/.claude/history.jsonl")
        var out: [SessionEntry] = []

        for dir in (try? fm.contentsOfDirectory(atPath: root)) ?? [] {
            for file in (try? fm.contentsOfDirectory(atPath: root + "/" + dir)) ?? [] where file.hasSuffix(".jsonl") {
                let path = root + "/" + dir + "/" + file
                guard let attrs = try? fm.attributesOfItem(atPath: path) else { continue }
                let mtime = (attrs[.modificationDate] as? Date ?? Date()).timeIntervalSince1970
                let size = (attrs[.size] as? NSNumber)?.intValue ?? 0
                var row: Row
                if let hit = old[path], hit.mtime == mtime, hit.size == size {
                    row = hit
                } else {
                    row = scan(path)
                    row.mtime = mtime
                    row.size = size
                }
                cache[path] = row

                let sid = String(file.dropLast(6))
                let h = history[sid] ?? History()
                var prompts = h.prompts
                if prompts.isEmpty, let p = row.lastPrompt, !p.isEmpty { prompts = [p] }
                // No stored title: use the first real prompt. Sessions that only ever ran a bare
                // slash command such as /login have nothing worth finding, so they are left out.
                let typed = prompts.first { !$0.hasPrefix("/") } ?? prompts.first { $0.contains(" ") }
                guard let title = row.title ?? typed.map({ Store.oneLine($0, 70) }) else { continue }

                // A session can change folder midway, but it stays filed under the folder it
                // started in. Pick the candidate that matches the name of its project folder.
                let candidates = ([row.cwd].compactMap { $0 } + h.projects).filter { !$0.isEmpty }
                let cwd = candidates.first { encode($0) == dir } ?? candidates.first ?? ""

                var e = SessionEntry(id: sid, title: title, cwd: cwd,
                                     lastUsed: Date(timeIntervalSince1970: h.last > 0 ? h.last : mtime),
                                     prompts: prompts)
                // Leave the home folder out, or a word from your username would match every session.
                let shown = cwd.hasPrefix(home + "/") ? String(cwd.dropFirst(home.count + 1)) : cwd
                e.head = (title + " " + shown).lowercased()
                e.body = prompts.joined(separator: "\n").lowercased()
                out.append(e)
            }
        }

        if let data = try? JSONEncoder().encode(cache) {
            try? data.write(to: URL(fileURLWithPath: cachePath), options: .atomic)
        }
        return out.sorted { $0.lastUsed > $1.lastUsed }
    }

    /// Claude Code names a project folder after the path, with every other character turned into "-".
    static func encode(_ path: String) -> String {
        String(path.unicodeScalars.map { s -> Character in
            let ok = s.isASCII && (CharacterSet.alphanumerics.contains(s))
            return ok ? Character(s) : "-"
        })
    }

    private static func readHistory(_ path: String) -> [String: History] {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [:] }
        var map: [String: History] = [:]
        for line in text.split(separator: "\n") {
            guard let obj = (try? JSONSerialization.jsonObject(with: Data(line.utf8))) as? [String: Any],
                  let sid = obj["sessionId"] as? String else { continue }
            var h = map[sid] ?? History()
            if let d = obj["display"] as? String {
                let p = d.trimmingCharacters(in: .whitespacesAndNewlines)
                if !p.isEmpty { h.prompts.append(String(p.prefix(600))) }
            }
            if let p = obj["project"] as? String, !h.projects.contains(p) { h.projects.append(p) }
            if let t = (obj["timestamp"] as? NSNumber)?.doubleValue { h.last = max(h.last, t / 1000) }
            map[sid] = h
        }
        return map
    }

    // MARK: Reading a transcript

    private static let window = 1 << 20

    private static func scan(_ path: String) -> Row {
        var row = Row(mtime: 0, size: 0)
        guard let data = try? Data(contentsOf: URL(fileURLWithPath: path), options: .alwaysMapped),
              !data.isEmpty else { return row }
        data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
            func field(_ type: String, _ key: String) -> String? {
                record(buf, marker: "\"type\":\"\(type)\"")?[key] as? String
            }
            row.title = field("custom-title", "customTitle") ?? field("ai-title", "aiTitle")
            row.lastPrompt = field("last-prompt", "lastPrompt")
            row.cwd = firstCwd(buf)
        }
        if let t = row.title?.trimmingCharacters(in: .whitespacesAndNewlines) { row.title = t.isEmpty ? nil : t }
        return row
    }

    /// The last record of a kind, looked for in the final megabyte and then the first.
    private static func record(_ buf: UnsafeRawBufferPointer, marker: String) -> [String: Any]? {
        let n = buf.count
        let tail = max(0, n - window)
        var found = lastMatch(buf, marker, from: tail, to: n)
        if found == nil && tail > 0 { found = lastMatch(buf, marker, from: 0, to: min(n, window)) }
        guard let at = found, let base = buf.baseAddress else { return nil }
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        var start = at
        while start > 0 && bytes[start - 1] != 10 && at - start < 65536 { start -= 1 }
        var end = at
        while end < n && bytes[end] != 10 && end - at < 65536 { end += 1 }
        let line = Data(bytes: base + start, count: end - start)
        return (try? JSONSerialization.jsonObject(with: line)) as? [String: Any]
    }

    private static func lastMatch(_ buf: UnsafeRawBufferPointer, _ marker: String, from: Int, to: Int) -> Int? {
        guard let base = buf.baseAddress, to > from else { return nil }
        let needle = Array(marker.utf8)
        var pos = from
        var last: Int?
        while pos < to, let p = memmem(base + pos, to - pos, needle, needle.count) {
            let at = base.distance(to: UnsafeRawPointer(p))
            last = at
            pos = at + needle.count
        }
        return last
    }

    /// The folder the session started in: the first `"cwd":"…"` field in the file.
    private static func firstCwd(_ buf: UnsafeRawBufferPointer) -> String? {
        guard let base = buf.baseAddress else { return nil }
        let needle = Array("\"cwd\":\"".utf8)
        guard let p = memmem(base, buf.count, needle, needle.count) else { return nil }
        let bytes = base.assumingMemoryBound(to: UInt8.self)
        let start = base.distance(to: UnsafeRawPointer(p)) + needle.count
        var end = start
        while end < buf.count && end - start < 4096 {
            if bytes[end] == 92 { end += 2; continue }   // backslash escapes the next byte
            if bytes[end] == 34 { break }                // closing quote
            end += 1
        }
        guard end < buf.count, bytes[end] == 34 else { return nil }
        var quoted = Data([34])
        quoted.append(Data(bytes: base + start, count: end - start))
        quoted.append(34)
        return (try? JSONSerialization.jsonObject(with: quoted, options: .fragmentsAllowed)) as? String
    }
}
