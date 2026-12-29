import CxSys
import Foundation

public enum CxSocket {
    public struct Failure: LocalizedError, CustomStringConvertible {
        public let description: String
        public var errorDescription: String? { description }
        public init(_ d: String) { description = d }
    }

    public struct TimedOut: Error, CustomStringConvertible {
        public var description: String { "timed out" }
    }

    static var isDefault: Bool { path == usual }
    /// `CX_SOCKET` wins so a dev instance or a test never meets the real server.
    public static var path: String {
        if let p = ProcessInfo.processInfo.environment["CX_SOCKET"], !p.isEmpty { return p }
        return usual
    }
    static var usual: String {
        #if os(macOS)
        return NSHomeDirectory() + "/Library/Application Support/ContermX/cx.sock"
        #else
        // A relative one is to be ignored, says the XDG specification.
        let state = ProcessInfo.processInfo.environment["XDG_STATE_HOME"].flatMap { $0.hasPrefix("/") ? $0 : nil }
        return (state ?? NSHomeDirectory() + "/.local/state") + "/conterm-x/cx.sock"
        #endif
    }

    public static func withAddress<R>(_ path: String, _ body: (UnsafePointer<sockaddr>, socklen_t) -> R) throws -> R {
        var a = sockaddr_un()
        a.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        let cap = MemoryLayout.size(ofValue: a.sun_path)
        guard bytes.count < cap else { throw Failure("socket path is too long (\(bytes.count) bytes, limit \(cap - 1)): \(path)") }
        withUnsafeMutableBytes(of: &a.sun_path) { $0.copyBytes(from: bytes) }
        return withUnsafePointer(to: &a) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    /// A connected socket, or nil when nobody is listening. `waits`: it blocks,
    /// in this too: Linux has who connects wait for one that is busy.
    public static func connect(_ path: String = path, waits: Bool = true) throws -> Int32? {
        let fd = cx_socket()
        guard fd >= 0 else { throw Failure("socket: \(String(cString: strerror(errno)))") }
        if !waits { _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK) }
        let rc: Int32
        do { rc = try withAddress(path) { sysConnect(fd, $0, $1) } } catch { close(fd); throw error }
        if rc == 0 { return fd }
        let e = errno
        close(fd)
        if e == ENOENT || e == ECONNREFUSED || e == EAGAIN && !waits { return nil }
        throw Failure("connect \(path): \(String(cString: strerror(e)))")
    }

    /// Connect, starting `cxd` first when nothing is listening.
    public static func connectOrStart(server: String, path: String = path) throws -> Int32 {
        if let fd = try connect(path) { return fd }
        let dir = (path as NSString).deletingLastPathComponent
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        #if os(macOS)
        if CxLaunchd.start(server, socket: path, log: dir + "/cxd.log"), let fd = try waitFor(path) { return fd }
        #endif
        var env = ProcessInfo.processInfo.environment
        env["CX_SOCKET"] = path
        let rc = withCStrings([server]) { argv in
            withCStrings(env.map { "\($0)=\($1)" }) { envp in
                cx_spawn_detached(server, argv, envp, dir + "/cxd.log")
            }
        }
        guard rc == 0 else { throw Failure("cannot start \(server): \(String(cString: strerror(rc)))") }
        if let fd = try waitFor(path) { return fd }
        throw Failure("cxd did not start; see \(dir)/cxd.log")
    }

    /// Three seconds for a server to come up.
    private static func waitFor(_ path: String) throws -> Int32? {
        for _ in 0..<300 {
            if let fd = try connect(path) { return fd }
            usleep(10_000)
        }
        return nil
    }

    /// Writes to standard error. A `FileHandle` ends the program when nobody
    /// reads there any more, as in `cx … 2>&1 | head`.
    public static func complain(_ d: Data) { _ = writeAll(2, d) }

    public static func writeAll(_ fd: Int32, _ data: Data) -> Bool {
        data.withUnsafeBytes { raw in
            var off = 0
            while off < raw.count {
                let n = write(fd, raw.baseAddress! + off, raw.count - off)
                if n > 0 { off += n; continue }
                if n < 0 && errno == EINTR { continue }
                if n < 0 && errno == EAGAIN {
                    var p = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                    poll(&p, 1, -1)
                    continue
                }
                return false
            }
            return true
        }
    }
    /// Reading and writing don't wait from here on. macOS has no way to say so
    /// for one write: it waits in spite of `MSG_DONTWAIT`.
    public static func unblock(_ fd: Int32) { _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK) }
    /// Sends as much as it takes now, and leaves the rest in `data`.
    public static func writeSome(_ fd: Int32, _ data: inout Data) {
        while !data.isEmpty {
            let n = data.withUnsafeBytes { write(fd, $0.baseAddress!, $0.count) }
            if n > 0 { data = data.dropFirst(n) } else if n == 0 || errno != EINTR { return }
        }
        data = Data()
    }
    /// What has not arrived by now shall not: somebody typed it who didn't see
    /// that nobody was there. For just before it is closed.
    public static func giveUp(_ fd: Int32) {
        var l = linger(l_onoff: 1, l_linger: 0)
        setsockopt(fd, SOL_SOCKET, SO_LINGER, &l, socklen_t(MemoryLayout<linger>.size))
    }

    /// One request, one reply.
    public static func call(_ fd: Int32, _ request: Cx.Request, timeoutMS: Int32 = 5000) throws -> Cx.Reply {
        try calls(fd, [request], timeoutMS: timeoutMS)[0]
    }

    /// Sends all of `requests` and then reads the answers. Over a network each
    /// question asked by itself costs the way there and back. Only for what the
    /// server answers at once: a block that takes its time is overtaken.
    public static func calls(_ fd: Int32, _ requests: [Cx.Request], timeoutMS: Int32 = 5000) throws -> [Cx.Reply] {
        guard !requests.isEmpty else { return [] }
        guard writeAll(fd, try requests.reduce(into: Data()) { $0 += try Cx.frame(json: $1) }) else {
            throw Failure("server closed the connection")
        }
        var parser = Cx.Parser(), replies: [Cx.Reply] = []
        var buf = [UInt8](repeating: 0, count: 65536)
        while true {
            while let (kind, payload) = try parser.next() {
                guard kind == .json else { continue }
                replies.append(try JSONDecoder().decode(Cx.Reply.self, from: payload))
                if replies.count == requests.count { return replies }
            }
            var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let r = poll(&p, 1, timeoutMS)
            if r < 0 && errno == EINTR { continue }
            guard r > 0 else { throw TimedOut() }
            let n = read(fd, &buf, buf.count)
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { throw Failure("server closed the connection") }
            parser.push(Data(buf[0..<n]))
        }
    }
}

/// Runs `body` with a NULL-terminated C array of `strings`.
public func withCStrings<R>(_ strings: [String], _ body: (UnsafePointer<UnsafeMutablePointer<CChar>?>) -> R) -> R {
    var p: [UnsafeMutablePointer<CChar>?] = strings.map { strdup($0) }
    p.append(nil)
    defer { p.forEach { free($0) } }
    return p.withUnsafeBufferPointer { body($0.baseAddress!) }
}
