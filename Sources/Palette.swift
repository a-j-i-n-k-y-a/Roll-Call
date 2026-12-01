import AppKit
import Carbon.HIToolbox
import SwiftUI

/// The two global shortcuts. Change the values here to use different keys.
///
/// - Control + Shift + Space: open or close the search window.
/// - Control + Shift + R: show or hide the Roll Call widget (hiding also closes the search window).
struct Shortcut {
    let id: UInt32
    let keyCode: UInt32
    let modifiers: UInt32
    let label: String

    static let search = Shortcut(id: 1, keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | shiftKey), label: "⌃⇧Space")
    static let widget = Shortcut(id: 2, keyCode: UInt32(kVK_ANSI_R), modifiers: UInt32(controlKey | shiftKey), label: "⌃⇧R")
}

/// System-wide keyboard shortcuts. They work while any app is in front and need no permission.
///
/// 1. `register` asks macOS to send us the key combination.
/// 2. When it is pressed, macOS calls the handler with the shortcut's id.
/// 3. The handler runs the action stored for that id.
enum HotKeys {
    private static var actions: [UInt32: () -> Void] = [:]
    private static var refs: [EventHotKeyRef] = []
    private static var installed = false

    /// Returns false when macOS refuses the shortcut, for example because it is already taken.
    @discardableResult
    static func register(_ s: Shortcut, action: @escaping () -> Void) -> Bool {
        if !installed {
            installed = true
            var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, event, _ in
                var hk = EventHotKeyID()
                GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                  nil, MemoryLayout<EventHotKeyID>.size, nil, &hk)
                let id = hk.id
                DispatchQueue.main.async { HotKeys.actions[id]?() }
                return noErr
            }, 1, &spec, nil, nil)
        }
        var ref: EventHotKeyRef?
        let id = EventHotKeyID(signature: OSType(0x524C_434C), id: s.id)   // "RLCL"
        guard RegisterEventHotKey(s.keyCode, s.modifiers, id, GetApplicationEventTarget(), 0, &ref) == noErr,
              let r = ref else {
            NSLog("RollCall: could not register the %@ shortcut", s.label)
            return false
        }
        refs.append(r)
        actions[s.id] = action
        return true
    }
}

final class PalettePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// The Spotlight-style search window.
///
/// 1. The shortcut calls `toggle`.
/// 2. `show` puts a fresh search view in the middle of the screen the mouse is on and gives it the keyboard.
/// 3. Picking a result, pressing Esc, or clicking anywhere else closes it.
final class Palette: NSObject, NSWindowDelegate {
    private let store: Store
    private var panel: PalettePanel?
    static let size = NSSize(width: 700, height: 520)

    init(store: Store) { self.store = store }

    func toggle() {
        if panel?.isVisible == true { hide() } else { show() }
    }

    func show() {
        store.index.refresh()
        let p = panel ?? makePanel()
        panel = p
        let view = PaletteView(store: store, index: store.index) { [weak self] in self?.hide() }
        p.contentView = NSHostingView(rootView: view)

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        let area = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let top = area.maxY - area.height * 0.16
        p.setFrame(NSRect(x: area.midX - Self.size.width / 2, y: top - Self.size.height,
                          width: Self.size.width, height: Self.size.height), display: true)
        p.makeKeyAndOrderFront(nil)
    }

    func hide() { panel?.orderOut(nil) }

    func windowDidResignKey(_ notification: Notification) { hide() }

    private func makePanel() -> PalettePanel {
        let p = PalettePanel(contentRect: NSRect(origin: .zero, size: Self.size),
                             styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.level = .modalPanel
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false          // the view draws its own, so the empty area below stays click-through
        p.hidesOnDeactivate = false
        p.delegate = self
        return p
    }
}

struct PaletteView: View {
    @ObservedObject var store: Store
    @ObservedObject var index: SessionIndex
    let close: () -> Void
    @State private var query = ""
    @State private var selected = 0
    @FocusState private var focused: Bool

    private static let rowHeight: CGFloat = 54
    private static let day: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "d MMM yyyy"
        return f
    }()

    private var hits: [SearchHit] { index.search(query, limit: 30) }

    var body: some View {
        let hits = self.hits
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").font(.system(size: 18, weight: .semibold)).foregroundColor(Theme.dim)
                TextField("Search Claude sessions", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundColor(.white)
                    .focused($focused)
                    .onSubmit { pick(hits.indices.contains(selected) ? hits[selected] : hits.first) }
                    .onKeyPress(.downArrow) { move(1); return .handled }
                    .onKeyPress(.upArrow) { move(-1); return .handled }
                    .onKeyPress(.escape) { close(); return .handled }
                if index.loading { ProgressView().controlSize(.small) }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)

            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)

            if hits.isEmpty {
                Text(index.loading ? "Reading your sessions…" : "No session matches “\(query)”.")
                    .font(.system(size: 13))
                    .foregroundColor(Theme.dim)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(hits.enumerated()), id: \.element.id) { i, hit in
                                row(hit, on: i == selected)
                                    .id(hit.id)
                                    .onTapGesture { pick(hit) }
                            }
                        }
                        .padding(6)
                    }
                    .frame(height: min(CGFloat(hits.count), 6.5) * (Self.rowHeight + 2) + 10)
                    .onChange(of: selected) { _, now in
                        if hits.indices.contains(now) { proxy.scrollTo(hits[now].id) }
                    }
                }
            }

            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1)
            HStack(spacing: 14) {
                Text("↑↓ move").foregroundColor(Theme.dim)
                Text("↩ open in Terminal").foregroundColor(Theme.dim)
                Text("esc close").foregroundColor(Theme.dim)
                Spacer()
                Circle().fill(Theme.lime).frame(width: 6, height: 6)
                Text("running now").foregroundColor(Theme.dim)
            }
            .font(.system(size: 11, weight: .medium))
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Theme.bg))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 22, y: 10)
        .padding(.horizontal, 30)
        .padding(.top, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .colorScheme(.dark)
        .onChange(of: query) { _, _ in selected = 0 }
        .onAppear { DispatchQueue.main.async { focused = true } }
    }

    private func move(_ by: Int) {
        let n = hits.count
        guard n > 0 else { return }
        selected = min(max(selected + by, 0), n - 1)
    }

    private func pick(_ hit: SearchHit?) {
        guard let hit = hit else { return }
        close()
        store.open(hit.entry)
    }

    private func row(_ hit: SearchHit, on: Bool) -> some View {
        let e = hit.entry
        return HStack(spacing: 10) {
            Circle().fill(store.session(e.id) != nil ? Theme.lime : Color.clear).frame(width: 6, height: 6)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(e.title).font(.system(size: 14, weight: .bold)).foregroundColor(.white).lineLimit(1)
                    Text(e.folder.isEmpty ? "unknown folder" : e.folder)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(Theme.lime.opacity(0.9))
                        .lineLimit(1)
                        .layoutPriority(1)
                    Spacer(minLength: 0)
                    Text(Self.day.string(from: e.lastUsed)).font(.system(size: 11)).foregroundColor(Theme.dim)
                }
                Text(Store.oneLine(hit.snippet, 110)).font(.system(size: 12)).foregroundColor(Theme.dim).lineLimit(1)
            }
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: Self.rowHeight)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.white.opacity(on ? 0.13 : 0)))
        .contentShape(Rectangle())
    }
}
