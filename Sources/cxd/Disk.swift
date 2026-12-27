import CxCore
import Foundation

/// All that the server keeps is written here, on a queue of its own and in
/// order, so that a slow disk never holds up a keystroke. What can't be written
/// is kept and tried again. Reading gives what was last asked to be written,
/// whether or not it is on the disk yet.
final class Disk: @unchecked Sendable {
    static let shared = Disk()

    private struct Job {
        /// Another whenever the file starts anew, so that what was written while
        /// more came can be told from what was overtaken.
        var start = 0
        /// All of the file, made when it is written. Nil if it is only added to.
        var whole: (() -> Data?)?
        var added = Data()
        var isRemoval = false
    }
    private let queue = DispatchQueue(label: "cxd.disk", qos: .utility)
    private let lock = NSLock()
    private var jobs: [String: Job] = [:]
    private var order: [String] = []
    private var starts = 0
    private var isWaiting = false
    private var failures = 0

    /// `make` is called later and on another queue, so it may only hold values.
    func write(_ path: String, _ make: @escaping () -> Data?) { change(path) { $0 = self.fresh(make) } }
    func write<T: Encodable>(_ path: String, json v: T) {
        write(path) {
            do { return try JSONEncoder().encode(v) } catch { log("cannot encode \(path): \(error)"); return nil }
        }
    }
    func append(_ path: String, _ d: Data) {
        change(path) {
            // After a removal it is a new file.
            if $0.isRemoval { $0 = self.fresh { Data() } }
            $0.added.append(d)
        }
    }
    func remove(_ path: String) { change(path) { $0 = self.fresh(nil); $0.isRemoval = true } }

    private func fresh(_ make: (() -> Data?)?) -> Job {
        starts += 1
        return Job(start: starts, whole: make)
    }
    private func change(_ path: String, _ body: (inout Job) -> Void) {
        lock.withLock {
            var j = jobs[path] ?? Job()
            if jobs[path] == nil { order.append(path) }
            body(&j)
            jobs[path] = j
            wait(0)
        }
    }
    private func wait(_ delay: Double) {
        guard !isWaiting else { return }
        isWaiting = true
        queue.asyncAfter(deadline: .now() + delay) { [self] in work() }
    }

    func contents(_ path: String) -> Data? {
        if let j = lock.withLock({ jobs[path] }) {
            if j.isRemoval { return nil }
            if let whole = j.whole { return whole().map { $0 + j.added } }
            // Being added to just now, and nobody could say how far that is.
            flush()
        }
        return FileManager.default.contents(atPath: path)
    }
    /// The files in a folder, those to be written included.
    func names(in dir: String) -> Set<String> {
        var all = Set((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? [])
        lock.withLock {
            for (p, j) in jobs where (p as NSString).deletingLastPathComponent == dir {
                let n = (p as NSString).lastPathComponent
                if j.isRemoval { all.remove(n) } else { all.insert(n) }
            }
        }
        return all
    }

    /// Until everything is written, or has been tried. Before the server goes.
    func flush() { queue.sync { work() } }

    private func work() {
        let now = lock.withLock { isWaiting = false; return order }
        var failed: String?
        for path in now {
            guard let j = lock.withLock({ jobs[path] }) else { continue }
            if let why = Self.run(path, j) { failed = "\(path): \(why)"; continue }
            lock.withLock {
                guard var newer = jobs[path], newer.start == j.start else { return }
                newer.whole = nil
                newer.added = Data(newer.added.dropFirst(j.added.count))
                if newer.added.isEmpty { jobs[path] = nil; order.removeAll { $0 == path } } else { jobs[path] = newer; wait(0) }
            }
        }
        guard let failed else { failures = 0; return }
        failures += 1
        // The first time and then now and again, or a full disk fills the log.
        if failures % 20 == 1 { log("cannot save \(failed); it is tried again") }
        lock.withLock { wait(min(30, Double(failures))) }
    }

    /// Nil once it is done, or why it isn't.
    private static func run(_ path: String, _ j: Job) -> String? {
        if j.isRemoval { return unlink(path) == 0 || errno == ENOENT ? nil : reason }
        guard let whole = j.whole else { return add(path, j.added) }
        guard let d = whole().map({ $0 + j.added }) else { return nil }
        // Beside it and then in its place, so that it is always whole.
        let new = path + ".new"
        unlink(new)
        let fd = create(new, O_WRONLY | O_CREAT | O_EXCL)
        guard fd >= 0 else { return reason }
        guard put(d, fd), fsync(fd) == 0 else { let why = reason; close(fd); unlink(new); return why }
        close(fd)
        return rename(new, path) == 0 ? nil : reason
    }
    private static func add(_ path: String, _ d: Data) -> String? {
        let fd = create(path, O_WRONLY | O_CREAT | O_APPEND)
        guard fd >= 0 else { return reason }
        defer { close(fd) }
        let end = lseek(fd, 0, SEEK_END)
        guard put(d, fd), fsync(fd) == 0 else {
            // Half of it would be there twice after the next try.
            let why = reason
            ftruncate(fd, end)
            return why
        }
        return nil
    }
    private static var reason: String { String(cString: strerror(errno)) }
    /// Only the user can read what is here: it has the text of terminals.
    private static func create(_ path: String, _ flags: Int32) -> Int32 {
        let fd = sysOpen(path, flags | O_CLOEXEC, 0o600)
        guard fd < 0, errno == ENOENT else { return fd }
        try? FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        return sysOpen(path, flags | O_CLOEXEC, 0o600)
    }
    private static func put(_ d: Data, _ fd: Int32) -> Bool {
        d.withUnsafeBytes { raw in
            var off = 0
            while off < raw.count {
                let n = sysWrite(fd, raw.baseAddress! + off, raw.count - off)
                if n > 0 { off += n } else if n < 0, errno == EINTR { continue } else { return false }
            }
            return true
        }
    }
}
