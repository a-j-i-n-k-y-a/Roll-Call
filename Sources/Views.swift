import SwiftUI

// MARK: - Theme

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255,
                  blue: Double(hex & 0xFF) / 255, opacity: 1)
    }
}

enum Theme {
    static let width: CGFloat = 348
    static let bg = Color(hex: 0x1C1C1E)
    static let card = Color(hex: 0x28282A)
    static let inner = Color(hex: 0x363639)
    static let lime = Color(hex: 0xD6F53F)
    static let dim = Color(hex: 0x9C9CA3)
    static let red = Color(hex: 0xEF3B36)
    static let palette: [Color] = [0x4F7DF7, 0xF772A6, 0xF79A45, 0x9B6CF5, 0x3CC9B4, 0xE8C83A].map { Color(hex: $0) }
    static func color(_ i: Int) -> Color { palette[i % palette.count] }
}

// MARK: - Mascot

/// Our mascot: a round little bot with an antenna.
struct Mascot: View {
    let color: Color
    let phase: Phase
    var size: CGFloat = 34

    var body: some View {
        let h = size * 1.2
        let body = size * 0.92
        VStack(spacing: 0) {
            Circle().fill(color).frame(width: size * 0.2, height: size * 0.2)
            Rectangle().fill(color).frame(width: max(1.5, size * 0.07), height: h - body - size * 0.2)
            ZStack {
                RoundedRectangle(cornerRadius: body * 0.36, style: .continuous).fill(color)
                HStack(spacing: size * 0.2) { eye; eye }
            }
            .frame(width: size, height: body)
        }
        .frame(width: size, height: h)
    }

    @ViewBuilder private var eye: some View {
        let dark = Color.black.opacity(0.75)
        switch phase {
        case .done, .idle:
            Capsule().fill(dark).frame(width: size * 0.2, height: max(2, size * 0.06))
        case .permission, .question:
            Circle().fill(dark).frame(width: size * 0.2, height: size * 0.2)
        case .working:
            Capsule().fill(dark).frame(width: size * 0.13, height: size * 0.22)
        }
    }
}

// MARK: - Small parts

struct IconButton: View {
    let symbol: String
    var size: CGFloat = 13
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundColor(.white.opacity(0.85))
                .frame(width: 24, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct Pill: View {
    let title: String
    var primary = false
    var enabled = true
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .bold))
                .foregroundColor(primary ? .black : .white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(primary ? Theme.lime : Color.white.opacity(0.14)))
                .opacity(enabled ? 1 : 0.4)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }
}

struct ProgressLine: View {
    let fraction: Double?
    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.12))
                Capsule().fill(Theme.lime.opacity(fraction == nil ? 0.45 : 1))
                    .frame(width: geo.size.width * CGFloat(min(max(fraction ?? 0.3, 0), 1)))
            }
        }
        .frame(height: 4)
    }
}

struct SessionSummary: View {
    let s: SessionState
    var big = false

    var body: some View {
        let p = s.progress
        VStack(alignment: .leading, spacing: 2) {
            Text(s.title)
                .font(.system(size: big ? 17 : 15, weight: .bold))
                .foregroundColor(.white)
                .lineLimit(1)
            if let note = s.note {
                Text(note).font(.system(size: 12, weight: .bold)).foregroundColor(Theme.lime).lineLimit(1)
            } else {
                Text(s.status)
                    .font(.system(size: 12, weight: s.needsAttention ? .bold : .regular))
                    .foregroundColor(s.needsAttention ? Theme.lime : Theme.dim)
                    .lineLimit(1)
            }
            HStack(spacing: 4) {
                Text(p.count).font(.system(size: 12, weight: .heavy)).foregroundColor(Theme.lime)
                Text(p.label).font(.system(size: 12, weight: .bold)).foregroundColor(.white.opacity(0.8)).lineLimit(1)
            }
            ProgressLine(fraction: p.fraction).padding(.top, 2)
        }
    }
}

// MARK: - Root

struct HeightKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

struct RootView: View {
    @ObservedObject var store: Store

    var body: some View {
        content
            .frame(width: Theme.width)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.bg))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.white.opacity(0.09), lineWidth: 1))
            .fixedSize(horizontal: false, vertical: true)
            .background(GeometryReader { geo in Color.clear.preference(key: HeightKey.self, value: geo.size.height) })
            .onPreferenceChange(HeightKey.self) { store.onHeight?($0) }
            .frame(maxHeight: .infinity, alignment: .top)
    }

    @ViewBuilder private var content: some View {
        if store.searching && !store.collapsed {
            SearchView(store: store, index: store.index)
        } else if let id = store.selected, let s = store.session(id), !store.collapsed {
            DetailView(store: store, s: s)
        } else {
            ListView(store: store)
        }
    }
}

// MARK: - List

struct ListView: View {
    @ObservedObject var store: Store

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Circle().fill(Theme.lime).frame(width: 7, height: 7)
                Text("Roll Call").font(.system(size: 15, weight: .heavy)).foregroundColor(.white)
                Text("\(store.sessions.count)").font(.system(size: 15, weight: .bold)).foregroundColor(Theme.dim)
                Spacer()
                HeaderButtons(store: store)
            }
            .padding(.horizontal, 6)

            if !store.collapsed {
                if store.sessions.isEmpty {
                    Text("No sessions yet. Start Claude Code in a terminal or in VS Code and it will show up here.")
                        .font(.system(size: 12))
                        .foregroundColor(Theme.dim)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
                }
                ForEach(store.sessions) { s in
                    SessionCard(store: store, s: s)
                }
            }
        }
        .padding(10)
    }
}

struct HeaderButtons: View {
    @ObservedObject var store: Store
    var body: some View {
        HStack(spacing: 2) {
            IconButton(symbol: "magnifyingglass") { store.openSearch() }
            IconButton(symbol: store.soundOn ? "speaker.wave.2.fill" : "speaker.slash.fill") { store.soundOn.toggle() }
            IconButton(symbol: store.collapsed ? "chevron.down" : "chevron.up") { store.collapsed.toggle() }
            IconButton(symbol: "xmark") { store.onHide?() }
        }
    }
}

struct SessionCard: View {
    @ObservedObject var store: Store
    let s: SessionState
    @State private var confirmClose = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                Mascot(color: Theme.color(s.colorIndex), phase: s.phase)
                SessionSummary(s: s)
                VStack(spacing: 4) {
                    IconButton(symbol: "arrow.up.right.square") { store.jump(s.id) }
                    if confirmClose {
                        Button(action: { store.remove(s.id) }) {
                            Text("Close")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(Capsule().fill(Theme.red))
                        }
                        .buttonStyle(.plain)
                    } else {
                        IconButton(symbol: "xmark") {
                            confirmClose = true
                            DispatchQueue.main.asyncAfter(deadline: .now() + 3) { confirmClose = false }
                        }
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { store.selected = s.id }

            if let p = s.permissions.first {
                PermissionBox(store: store, s: s, p: p)
            } else if let q = s.question {
                QuestionBox(store: store, s: s, q: q)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Theme.lime, lineWidth: s.needsAttention ? 2 : 0)
        )
    }
}

// MARK: - Search

/// Search every past session by title, folder or prompt. Clicking a result opens it.
struct SearchView: View {
    @ObservedObject var store: Store
    @ObservedObject var index: SessionIndex
    @State private var query = ""
    @FocusState private var focused: Bool

    private static let rowHeight: CGFloat = 60
    private static let day: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "d MMM"
        return f
    }()

    var body: some View {
        let hits = index.search(query)
        VStack(spacing: 8) {
            HStack(spacing: 6) {
                IconButton(symbol: "chevron.left") { store.searching = false }
                Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .semibold)).foregroundColor(Theme.dim)
                TextField("Search sessions", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(.white)
                    .focused($focused)
                    .onSubmit { if let first = hits.first { store.open(first.entry) } }
                if index.loading { ProgressView().controlSize(.small) }
                IconButton(symbol: "xmark") { store.onHide?() }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.card))

            if hits.isEmpty {
                Text(index.loading ? "Reading your sessions…" : "No session matches “\(query)”.")
                    .font(.system(size: 12))
                    .foregroundColor(Theme.dim)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(hits) { hit in row(hit) }
                    }
                }
                .frame(height: min(CGFloat(hits.count) * (Self.rowHeight + 6) - 6, 390))
            }
        }
        .padding(10)
        .colorScheme(.dark)
        .onAppear {
            focused = true
            index.refresh()
        }
        .onExitCommand { store.searching = false }
    }

    private func row(_ hit: SearchHit) -> some View {
        let e = hit.entry
        let live = store.session(e.id) != nil
        return Button(action: { store.open(e) }) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    if live { Circle().fill(Theme.lime).frame(width: 6, height: 6) }
                    Text(e.title).font(.system(size: 13, weight: .bold)).foregroundColor(.white).lineLimit(1)
                    Spacer(minLength: 0)
                    Text(Self.day.string(from: e.lastUsed)).font(.system(size: 11)).foregroundColor(Theme.dim)
                }
                Text(e.folder.isEmpty ? "unknown folder" : e.folder)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(Theme.lime.opacity(0.9))
                    .lineLimit(1)
                Text(Store.oneLine(hit.snippet, 90))
                    .font(.system(size: 11))
                    .foregroundColor(Theme.dim)
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: Self.rowHeight)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.card))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(e.cwd)
    }
}

// MARK: - Prompts

struct PermissionBox: View {
    @ObservedObject var store: Store
    let s: SessionState
    let p: PermissionPrompt

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(p.summary)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundColor(.white.opacity(0.92))
                .lineLimit(10)
                .fixedSize(horizontal: false, vertical: true)
            if s.permissions.count > 1 {
                Text("+\(s.permissions.count - 1) more waiting").font(.system(size: 11)).foregroundColor(Theme.dim)
            }
            HStack(spacing: 6) {
                Pill(title: "Allow", primary: true) { store.decide(s.id, allow: true) }
                Pill(title: "Deny") { store.decide(s.id, allow: false) }
                Pill(title: "In \(s.hostLabel)") { store.handOff(s.id) }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.inner))
    }
}

struct QuestionBox: View {
    @ObservedObject var store: Store
    let s: SessionState
    let q: QuestionPrompt
    @State private var picked: [Int: [String]] = [:]

    private var ready: Bool { q.items.allSatisfy { !(picked[$0.id] ?? []).isEmpty } }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            ForEach(q.items) { item in
                VStack(alignment: .leading, spacing: 6) {
                    if !item.header.isEmpty {
                        Text(item.header.uppercased())
                            .font(.system(size: 10, weight: .heavy))
                            .foregroundColor(.black)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 4).fill(Theme.lime))
                    }
                    Text(item.question)
                        .font(.system(size: 13, weight: .bold))
                        .foregroundColor(.white)
                        .fixedSize(horizontal: false, vertical: true)
                    ForEach(item.options, id: \.self) { option in
                        optionRow(item, option)
                    }
                }
            }
            HStack(spacing: 6) {
                Pill(title: "Send", primary: ready, enabled: ready) { store.answer(s.id, selections: picked) }
                Pill(title: "Type in \(s.hostLabel)") { store.handOff(s.id) }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Theme.inner))
    }

    private func optionRow(_ item: QuestionItem, _ option: String) -> some View {
        let on = (picked[item.id] ?? []).contains(option)
        return Button(action: {
            var cur = picked[item.id] ?? []
            if item.multi {
                if on { cur.removeAll { $0 == option } } else { cur.append(option) }
            } else {
                cur = [option]
            }
            picked[item.id] = cur
        }) {
            HStack(spacing: 8) {
                Image(systemName: on ? "largecircle.fill.circle" : "circle")
                    .font(.system(size: 11))
                    .foregroundColor(on ? Theme.lime : Theme.dim)
                Text(option).font(.system(size: 12.5, weight: .semibold)).foregroundColor(.white)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 6)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(on ? 0.14 : 0.07)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Detail

struct DetailView: View {
    @ObservedObject var store: Store
    let s: SessionState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                IconButton(symbol: "chevron.left") { store.selected = nil }
                ForEach(store.sessions) { other in
                    Button(action: { store.selected = other.id }) {
                        Mascot(color: Theme.color(other.colorIndex), phase: other.phase, size: 13)
                            .padding(4)
                            .background(RoundedRectangle(cornerRadius: 6)
                                .fill(Color.white.opacity(other.id == s.id ? 0.16 : 0)))
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
                IconButton(symbol: "arrow.up.right.square") { store.jump(s.id) }
                HeaderButtons(store: store)
            }

            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    Mascot(color: Theme.color(s.colorIndex), phase: s.phase, size: 40)
                    SessionSummary(s: s, big: true)
                }

                if let p = s.permissions.first {
                    PermissionBox(store: store, s: s, p: p)
                } else if let q = s.question {
                    QuestionBox(store: store, s: s, q: q)
                }

                Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1)

                if !s.todos.isEmpty {
                    ForEach(planRows) { t in
                        row(state: t.status == "completed" ? .done : (t.status == "in_progress" ? .running : nil),
                            symbol: "list.bullet", title: t.content)
                    }
                    Rectangle().fill(Color.white.opacity(0.1)).frame(height: 1)
                }

                if s.steps.isEmpty {
                    Text(s.prompt.isEmpty ? "Nothing has run yet." : Store.oneLine(s.prompt, 120))
                        .font(.system(size: 12))
                        .foregroundColor(Theme.dim)
                } else {
                    ForEach(s.steps.suffix(6)) { step in
                        row(state: step.state, symbol: Self.symbol(step.kind), title: step.title)
                    }
                }

                if !s.termCmd.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 5) {
                            Image(systemName: "terminal").font(.system(size: 10, weight: .bold))
                            Text("Terminal").font(.system(size: 11, weight: .semibold, design: .monospaced))
                        }
                        .foregroundColor(.white.opacity(0.9))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Color.white.opacity(0.1)))
                        Text("$ " + Store.oneLine(s.termCmd, 200))
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundColor(Theme.lime)
                            .lineLimit(2)
                        if !s.termOut.isEmpty {
                            Text(s.termOut)
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(.white.opacity(0.8))
                                .lineLimit(3)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.black.opacity(0.45)))
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Theme.lime, lineWidth: s.needsAttention ? 2 : 0))
        }
        .padding(10)
    }

    /// Up to six plan rows, centred on the one in progress.
    private var planRows: [Todo] {
        let all = s.todos
        guard all.count > 6 else { return all }
        let cur = all.firstIndex { $0.status != "completed" } ?? all.count - 1
        let start = min(max(cur - 2, 0), all.count - 6)
        return Array(all[start..<start + 6])
    }

    static func symbol(_ k: StepKind) -> String {
        switch k {
        case .terminal: return "terminal"
        case .edit: return "pencil"
        case .read: return "doc.text"
        case .search: return "magnifyingglass"
        case .web: return "globe"
        case .agent: return "person.2"
        case .other: return "wrench.and.screwdriver"
        }
    }

    private func row(state: StepState?, symbol: String, title: String) -> some View {
        HStack(spacing: 8) {
            Group {
                switch state {
                case .some(.done): Image(systemName: "checkmark.circle.fill").foregroundColor(Theme.dim)
                case .some(.failed): Image(systemName: "xmark.circle.fill").foregroundColor(Theme.red)
                case .some(.running): Image(systemName: "circle.dotted").foregroundColor(Theme.lime)
                case .none: Image(systemName: "circle").foregroundColor(Theme.dim.opacity(0.6))
                }
            }
            .font(.system(size: 13))
            .frame(width: 16)
            Image(systemName: symbol).font(.system(size: 10.5)).foregroundColor(Theme.dim).frame(width: 14)
            Text(title)
                .font(.system(size: 12.5, weight: state == .some(.running) ? .bold : .medium))
                .foregroundColor(state == .some(.running) ? .white : .white.opacity(0.75))
                .lineLimit(1)
            Spacer(minLength: 0)
        }
    }
}
