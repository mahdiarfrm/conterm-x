import CxCore
import CxSys
import Foundation

/// The server's side of one `cx-hold`, the process that keeps a shell and its
/// pty. The holder reads the pty and shares what it read; this server reads it
/// from there, and types into the pty itself. When the server goes, whether it
/// crashed or made way for an update, the next one finds the holders by their
/// sockets.
final class Hold {
    static let capacity = UInt64(4 << 20)
    /// Short: a socket's whole path may only have about a hundred characters.
    private static let folder = (CxSocket.path as NSString).deletingPathExtension + "-h"
    static let program = CxTools.directory + "/cx-hold"

    let pid: pid_t
    let pty: Int32
    let ring: OpaquePointer
    /// What an earlier server asked it to keep.
    let meta: Data
    private let holder: pid_t
    private let connection: Int32
    private var snapshot: Int32
    private let snapshotLength: Int
    private var source: DispatchSourceRead?
    private var watch: ExitWatch?
    /// It has gone without being told to.
    private(set) var isLost = false
    var onNews: (() -> Void)?

    /// Starts a shell under a holder of its own.
    convenience init(shell: String, argv: [String], env: [String: String], cwd: String?, home: String, size: Cx.Size) throws {
        try? FileManager.default.createDirectory(atPath: Self.folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        var socket = Self.folder + "/" + String(UInt32.random(in: .min ... .max), radix: 36)
        if (try? CxSocket.withAddress(socket) { _, _ in }) == nil {
            log("\(Self.folder) is too long a path: shells will end with the server")
            socket = ""
        }
        let words = [Self.program, socket, cwd ?? "", home] + [size.cols, size.rows, size.xpix, size.ypix].map(String.init) + [shell] + argv
        var fd: Int32 = -1, env = env
        env["CX_FILES"] = Files.given
        let child = withCStrings(words) { a in withCStrings(env.map { "\($0)=\($1)" }) { e in cx_hold_spawn(Self.program, a, e, &fd) } }
        guard child > 0 else { throw CxSocket.Failure("cannot start \(Self.program): \(String(cString: strerror(errno)))") }
        guard let made = Self.greeting(fd) else {
            close(fd)
            var s: Int32 = 0
            waitpid(child, &s, 0)
            throw CxSocket.Failure("cannot start \(shell)")
        }
        self.init(made, fd)
    }

    private typealias Greeting = (hello: cx_hold_hello, meta: Data, fds: [Int32], ring: OpaquePointer)
    private static func greeting(_ fd: Int32) -> Greeting? {
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        var hello = cx_hold_hello(), fds: [Int32] = [-1, -1, -1], count: Int32 = 0
        guard cx_hold_receive(fd, &hello, MemoryLayout<cx_hold_hello>.size, &fds, 3, &count) == 0 else { return nil }
        fds = Array(fds.prefix(Int(count)))
        var meta = Data(count: Int(hello.meta_length))
        guard hello.magic == CX_HOLD_MAGIC, hello.version == CX_HOLD_VERSION, fds.count >= 2,
              meta.isEmpty || meta.withUnsafeMutableBytes({ cx_hold_receive(fd, $0.baseAddress, $0.count, nil, 0, nil) }) == 0,
              let ring = cx_ring_map(fds[1]) else { fds.forEach { close($0) }; return nil }
        close(fds[1])
        return (hello, meta, fds, ring)
    }

    private init(_ g: Greeting, _ fd: Int32) {
        connection = fd
        pid = g.hello.pid
        holder = g.hello.holder
        pty = g.fds[0]
        ring = g.ring
        meta = g.meta
        snapshot = g.fds.count > 2 ? g.fds[2] : -1
        snapshotLength = Int(g.hello.snapshot_length)
    }

    /// Those an earlier server left behind.
    static func all() -> [Hold] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).compactMap { name in
            let path = folder + "/" + name
            let there: Int32?
            // Any other failure is this server's, and the shell can still be
            // reached by the next.
            do { there = try CxSocket.connect(path) } catch { log("cannot reach the holder at \(path): \(error)"); return nil }
            guard let fd = there else { unlink(path); return nil }
            guard let g = greeting(fd) else {
                close(fd)
                log("the holder at \(path) doesn't answer, or is of a version this one can't serve")
                return nil
            }
            return Hold(g, fd)
        }
    }

    func listen() {
        // Collects it when it was started by this very process; after a server
        // has replaced itself that includes those it started before.
        var s: Int32 = 0
        if waitpid(holder, &s, WNOHANG) == 0 { watch = ExitWatch(holder) { [holder] in var s: Int32 = 0; waitpid(holder, &s, WNOHANG) } }
        let r = DispatchSource.makeReadSource(fileDescriptor: connection, queue: .main)
        r.setEventHandler { [weak self] in self?.readable() }
        r.setCancelHandler { [connection, pty] in close(connection); close(pty) }
        source = r
        r.resume()
        // What was there before anyone listened.
        DispatchQueue.main.async { [weak self] in self?.onNews?() }
    }

    private func readable() {
        var b = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = read(connection, &b, b.count)
            if n > 0 { continue }
            if n < 0 && errno == EINTR { continue }
            if n < 0 && errno == EAGAIN { break }
            isLost = true
            source?.suspend()
            suspended = true
            break
        }
        onNews?()
    }
    private var suspended = false

    /// What the program printed, as far as it lies in one piece. Stays as it is
    /// until a later snapshot.
    func output(from at: UInt64, to end: UInt64) -> UnsafeRawBufferPointer {
        var n = 0
        let p = cx_ring_at(ring, at, min(end - at, 65536), &n)
        return UnsafeRawBufferPointer(start: p, count: n)
    }
    func seen(_ at: UInt64) { if cx_ring_set_seen(ring, at) != 0 { send(CX_HOLD_WAKE) } }

    /// Set once the shell has ended and all it printed can be read.
    var exitStatus: Int32? {
        var s: Int32 = 0
        return cx_ring_exited(ring, &s) != 0 ? s : nil
    }

    func withSnapshot<R>(_ body: (UnsafeRawBufferPointer) -> R) -> R? {
        guard snapshot >= 0, snapshotLength > 0, let m = mmap(nil, snapshotLength, PROT_READ, MAP_SHARED, snapshot, 0), m != MAP_FAILED else { return nil }
        defer { munmap(m, snapshotLength); close(snapshot); snapshot = -1 }
        return body(UnsafeRawBufferPointer(start: m, count: snapshotLength))
    }

    /// The screen after the first `at` bytes. With none the output before them
    /// is let go all the same.
    @discardableResult func keep(snapshot s: UnsafeRawBufferPointer, at: UInt64) -> Bool {
        var fd: Int32 = -1
        if s.count > 0 {
            fd = cx_memory_from(s.baseAddress, s.count)
            guard fd >= 0 else { return false }
        }
        defer { if fd >= 0 { close(fd) } }
        return send(CX_HOLD_SNAPSHOT, at, fd: fd)
    }
    func keep(_ meta: Data) { send(CX_HOLD_META, data: meta) }
    func signal(_ s: Int32) { send(CX_HOLD_SIGNAL, UInt64(s)) }

    /// Hangs up, if the shell still runs, and lets the holder go.
    func end() {
        send(CX_HOLD_END)
        if suspended { source?.resume(); suspended = false }
        source?.cancel()
        source = nil
        onNews = nil
    }

    @discardableResult private func send<K: BinaryInteger>(_ kind: K, _ value: UInt64 = 0, data: Data = Data(), fd: Int32 = -1) -> Bool {
        var m = cx_hold_message()
        m.kind = UInt8(kind)
        m.length = UInt32(data.count)
        m.value = value
        var f = fd
        return data.withUnsafeBytes { d in
            cx_hold_send(connection, &m, MemoryLayout<cx_hold_message>.size, d.baseAddress, d.count, &f, fd >= 0 ? 1 : 0) == 0
        }
    }

    deinit {
        source?.cancel()
        if snapshot >= 0 { close(snapshot) }
        cx_ring_unmap(ring)
    }
}
