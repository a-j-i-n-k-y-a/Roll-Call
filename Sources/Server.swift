import Foundation

/// Local Unix-socket server the hook script talks to.
///
/// Flow:
/// 1. The hook script connects and sends: header lines, a blank line, the hook JSON, then a NUL byte.
/// 2. `mode=event` connections are closed straight away (fire and forget).
/// 3. `mode=wait` connections stay open until the widget replies (Allow / Deny / answer),
///    or until the hook goes away (answered in the terminal, timed out, session killed).
///
/// A reply can only travel back on the connection the hook itself opened,
/// so no other process can inject an approval.
final class SocketServer {
    struct Message {
        let conn: Int
        let headers: [String: String]
        let body: Data
    }

    enum StartError: Error { case alreadyRunning, failed(String) }

    private let path: String
    private var listenFD: Int32 = -1
    private var nextID = 1
    private var waiting: [Int: (fd: Int32, source: DispatchSourceRead)] = [:]  // main thread only

    var onMessage: ((Message) -> Void)?  // called on main
    var onGone: ((Int) -> Void)?         // called on main

    init(path: String) { self.path = path }

    func start() throws {
        signal(SIGPIPE, SIG_IGN)
        if Self.canConnect(path) { throw StartError.alreadyRunning }
        unlink(path)

        listenFD = socket(AF_UNIX, SOCK_STREAM, 0)
        guard listenFD >= 0 else { throw StartError.failed("socket") }
        var addr = sockaddr_un()
        guard Self.fill(&addr, path) else { throw StartError.failed("socket path too long") }
        let len = socklen_t(MemoryLayout<sockaddr_un>.size)
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listenFD, $0, len) }
        }
        guard bound == 0 else { throw StartError.failed("bind") }
        chmod(path, 0o600)
        guard listen(listenFD, 64) == 0 else { throw StartError.failed("listen") }

        let thread = Thread { [weak self] in self?.acceptLoop() }
        thread.name = "rollcall-accept"
        thread.start()
    }

    func stop() {
        if listenFD >= 0 { close(listenFD) }
        unlink(path)
    }

    /// Send the hook's stdout back and finish the connection.
    func reply(_ conn: Int, _ text: String) {
        guard let w = waiting.removeValue(forKey: conn) else { return }
        let bytes = Array(text.utf8)
        var sent = 0
        while sent < bytes.count {
            let n = bytes[sent...].withUnsafeBytes { write(w.fd, $0.baseAddress, $0.count) }
            if n <= 0 { break }
            sent += n
        }
        w.source.cancel()  // cancel handler closes the fd
    }

    // MARK: - internals

    private static func fill(_ addr: inout sockaddr_un, _ path: String) -> Bool {
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { return false }
        withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: bytes) }
        return true
    }

    private static func canConnect(_ path: String) -> Bool {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return false }
        defer { close(fd) }
        var addr = sockaddr_un()
        guard fill(&addr, path) else { return false }
        let len = socklen_t(MemoryLayout<sockaddr_un>.size)
        return withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, len) }
        } == 0
    }

    private func acceptLoop() {
        while true {
            let fd = accept(listenFD, nil, nil)
            if fd < 0 {
                if errno == EINTR { continue }
                return
            }
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in self?.readMessage(fd) }
        }
    }

    private func readMessage(_ fd: Int32) {
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var data = Data()
        var buf = [UInt8](repeating: 0, count: 65536)
        var complete = false
        while data.count < 8_000_000 {
            let n = read(fd, &buf, buf.count)
            if n <= 0 { break }
            if let z = buf[0..<n].firstIndex(of: 0) {
                data.append(contentsOf: buf[0..<z])
                complete = true
                break
            }
            data.append(contentsOf: buf[0..<n])
        }
        guard complete, let split = data.range(of: Data([10, 10])) else {
            close(fd)
            return
        }

        var headers: [String: String] = [:]
        let head = String(decoding: data[data.startIndex..<split.lowerBound], as: UTF8.self)
        for line in head.split(separator: "\n") {
            if let eq = line.firstIndex(of: "=") {
                headers[String(line[..<eq])] = String(line[line.index(after: eq)...])
            }
        }
        let body = Data(data[split.upperBound...])

        DispatchQueue.main.async { [weak self] in
            guard let self = self else { close(fd); return }
            let id = self.nextID
            self.nextID += 1
            if headers["mode"] == "wait" {
                // Watch for the hook going away while we hold its connection open.
                let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
                src.setEventHandler { [weak self] in
                    var b: UInt8 = 0
                    let n = recv(fd, &b, 1, MSG_DONTWAIT)
                    if n == 0 || (n < 0 && errno != EAGAIN && errno != EINTR) {
                        guard let self = self, let w = self.waiting.removeValue(forKey: id) else { return }
                        w.source.cancel()
                        self.onGone?(id)
                    }
                }
                src.setCancelHandler { close(fd) }
                self.waiting[id] = (fd, src)
                src.resume()
            } else {
                close(fd)
            }
            self.onMessage?(Message(conn: id, headers: headers, body: body))
        }
    }
}
