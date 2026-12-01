import AppKit
import SwiftUI

/// Roll Call: a floating widget listing every running Claude Code session.
///
/// 1. Claude Code hooks run `~/.rollcall/rollcall-send`, which sends each event to our Unix socket.
/// 2. `Store` turns events into session cards.
/// 3. Clicking Allow / Deny / an answer sends the decision back down the hook's own connection.

final class FloatingPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let store = Store()
    var server: SocketServer!
    var panel: FloatingPanel!
    var statusItem: NSStatusItem!
    var palette: Palette!
    var searchKeyOK = false
    var widgetKeyOK = false

    func applicationDidFinishLaunching(_ note: Notification) {
        let dir = NSHomeDirectory() + "/.rollcall"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        chmod(dir, 0o700)

        server = SocketServer(path: dir + "/sock")
        server.onMessage = { [weak self] m in self?.store.handle(conn: m.conn, headers: m.headers, body: m.body) }
        server.onGone = { [weak self] id in self?.store.connectionGone(id) }
        store.reply = { [weak self] conn, text in self?.server.reply(conn, text) }
        store.onHide = { [weak self] in self?.panel.orderOut(nil) }
        store.onHeight = { [weak self] h in self?.setHeight(h) }
        // The search box needs the keyboard, so the panel has to become the key window.
        store.onSearch = { [weak self] in self?.panel.makeKeyAndOrderFront(nil) }

        do {
            try server.start()
        } catch SocketServer.StartError.alreadyRunning {
            NSApp.terminate(nil)
            return
        } catch {
            let alert = NSAlert()
            alert.messageText = "Roll Call could not start"
            alert.informativeText = "Could not open \(dir)/sock (\(error))."
            alert.runModal()
            NSApp.terminate(nil)
            return
        }

        buildPanel()
        palette = Palette(store: store)
        searchKeyOK = HotKeys.register(.search) { [weak self] in self?.palette.toggle() }
        widgetKeyOK = HotKeys.register(.widget) { [weak self] in self?.toggleWidget() }
        buildStatusItem()

        // Sessions that were already running send no event until their next prompt, so look them up.
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let found = Running.scan()
            DispatchQueue.main.async { self?.store.restore(found) }
        }

        // Debug aid: `kill -USR1 <pid>` writes a one-line-per-session summary to ~/.rollcall/state.txt.
        signal(SIGUSR1, SIG_IGN)
        let src = DispatchSource.makeSignalSource(signal: SIGUSR1, queue: .main)
        src.setEventHandler { [weak self] in
            guard let self = self else { return }
            let lines = self.store.sessions.map { s in
                "\(s.title) | \(s.status) | phase=\(s.phase) | steps=\(s.steps.count) todos=\(s.todos.count) "
                    + "| host=\(s.bundle) term=\(s.term) entry=\(s.entry) tty=\(s.tty) "
                    + "| prompts=\(s.permissions.count + (s.question == nil ? 0 : 1))"
            }
            try? (lines.joined(separator: "\n") + "\n").write(toFile: dir + "/state.txt", atomically: true, encoding: .utf8)
        }
        src.resume()
        debugSignal = src
    }

    private var debugSignal: DispatchSourceSignal?

    func applicationWillTerminate(_ note: Notification) {
        server?.stop()
    }

    private func buildPanel() {
        let screen = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let h: CGFloat = 120
        let frame = NSRect(x: screen.maxX - Theme.width - 16, y: screen.maxY - h - 12, width: Theme.width, height: h)
        panel = FloatingPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                              backing: .buffered, defer: false)
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true

        let host = NSHostingView(rootView: RootView(store: store))
        host.sizingOptions = []
        panel.contentView = host
        panel.orderFrontRegardless()
    }

    /// Resize to fit the content, keeping the top-right corner where it is.
    private func setHeight(_ height: CGFloat) {
        guard let panel = panel, height > 1 else { return }
        let maxH = (panel.screen ?? NSScreen.main)?.visibleFrame.height ?? 900
        let h = min(height, maxH - 24)
        var f = panel.frame
        guard abs(f.height - h) > 0.5 else { return }
        f.origin.y = f.maxY - h
        f.size.height = h
        panel.setFrame(f, display: true)
        panel.invalidateShadow()
    }

    private func buildStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItem.button?.image = NSImage(systemSymbolName: "person.3.fill", accessibilityDescription: "Roll Call")
        let menu = NSMenu()
        let search = searchKeyOK ? "Search Sessions  (\(Shortcut.search.label))" : "Search Sessions"
        menu.addItem(withTitle: search, action: #selector(searchSessions), keyEquivalent: "").target = self
        let toggle = widgetKeyOK ? "Show / Hide Roll Call  (\(Shortcut.widget.label))" : "Show / Hide Roll Call"
        menu.addItem(withTitle: toggle, action: #selector(toggleWidget), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Show Roll Call", action: #selector(showPanel), keyEquivalent: "").target = self
        menu.addItem(withTitle: "Hide Roll Call", action: #selector(hidePanel), keyEquivalent: "").target = self
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Roll Call", action: #selector(quit), keyEquivalent: "q").target = self
        statusItem.menu = menu
    }

    @objc func searchSessions() { palette.show() }

    /// Show the widget with every session listed, or hide it together with the search window.
    @objc func toggleWidget() {
        if panel.isVisible {
            palette.hide()
            panel.orderOut(nil)
        } else {
            store.searching = false
            store.selected = nil
            store.collapsed = false
            panel.orderFrontRegardless()
        }
    }
    @objc func showPanel() { panel.orderFrontRegardless() }
    @objc func hidePanel() { panel.orderOut(nil) }
    @objc func quit() { NSApp.terminate(nil) }
}

// MARK: - Entry point

let args = CommandLine.arguments
if let i = args.firstIndex(of: "--snapshot"), args.count > i + 2 {
    // Render a demo state to a PNG, for checking the UI without opening the widget.
    Snapshot.render(state: args[i + 1], to: args[i + 2])
    exit(0)
}

if let i = args.firstIndex(of: "--search") {
    // Print what the search view would list for a query, without opening the widget.
    let index = SessionIndex()
    index.entries = SessionIndex.build()
    let query = args.count > i + 1 ? args[i + 1] : ""
    print("\(index.entries.count) sessions indexed")
    for hit in index.search(query, limit: 12) {
        let e = hit.entry
        print("\(e.id)  \(e.title)\n    \(e.cwd)\n    \(Jumper.resumeCommand(id: e.id, cwd: e.cwd) ?? "<cannot resume>")")
    }
    exit(0)
}

if args.contains("--running") {
    // Print the sessions Roll Call would restore on start.
    for f in Running.scan() {
        print("\(f.id) | \(f.cwd) | tty=\(f.tty) | host=\(f.bundle) | \(f.busy ? "busy" : "idle")")
    }
    exit(0)
}

if args.contains("--selftest") {
    Snapshot.selfTest()
    exit(0)
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.accessory)
app.run()
