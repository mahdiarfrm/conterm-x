import Dispatch
import Foundation

// Says on the main queue when a file descriptor can be read or written.
//
// On Linux not by a dispatch source: when the other end hangs up, libdispatch
// reports what can be read and then takes the source apart, on a thread of its
// own. A source that is cancelled on hearing the first is taken apart twice,
// for which libdispatch ends the process ("Source finalized twice").

#if !os(Linux)
typealias FileWatch = any DispatchSourceProtocol

func watchFile(_ fd: Int32, writes: Bool = false) -> FileWatch {
    if writes { return DispatchSource.makeWriteSource(fileDescriptor: fd, queue: .main) }
    return DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
}
#else
func watchFile(_ fd: Int32, writes: Bool = false) -> FileWatch { FileWatch(fd, writes: writes) }

/// As a dispatch source is used here: from the main queue only, silent until
/// resumed, and with the descriptor let go of before the cancel handler runs.
final class FileWatch {
    private let id: UInt64
    init(_ fd: Int32, writes: Bool) { id = PollLoop.shared.add(fd, Int16(writes ? POLLOUT : POLLIN)) }
    deinit { cancel() }

    func setEventHandler(_ h: @escaping () -> Void) { PollLoop.shared.watched[id]?.onEvent = h }
    func setCancelHandler(_ h: @escaping () -> Void) { PollLoop.shared.watched[id]?.onCancel = h }
    func resume() { PollLoop.shared.set(id, isOn: true) }
    func suspend() { PollLoop.shared.set(id, isOn: false) }
    func cancel() { PollLoop.shared.cancel(id) }
}

/// One thread that waits for all of them. A descriptor that is ready is left
/// out until its handler has run, so nothing is said twice.
private final class PollLoop: @unchecked Sendable {
    static let shared = PollLoop()

    struct Watched {
        let fd: Int32
        let events: Int16
        var isOn = false
        var onEvent: () -> Void = {}
        var onCancel: () -> Void = {}
    }
    /// Used on the main queue only.
    var watched: [UInt64: Watched] = [:]
    private var last: UInt64 = 0

    private let lock = NSLock()
    private var armed: [UInt64: (fd: Int32, events: Int16)] = [:]
    private var cancelled: [() -> Void] = []
    private var ends: [Int32] = [-1, -1]

    private init() {
        guard pipe(&ends) == 0 else { log("poll: \(String(cString: strerror(errno)))"); exit(1) }
        for fd in ends {
            _ = fcntl(fd, F_SETFL, O_NONBLOCK)
            _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        }
        Thread.detachNewThread { [self] in run() }
    }

    func add(_ fd: Int32, _ events: Int16) -> UInt64 {
        last += 1
        watched[last] = .init(fd: fd, events: events)
        return last
    }

    func set(_ id: UInt64, isOn: Bool) {
        guard let w = watched[id], w.isOn != isOn else { return }
        watched[id]?.isOn = isOn
        lock.withLock { armed[id] = isOn ? (w.fd, w.events) : nil }
        wake()
    }

    func cancel(_ id: UInt64) {
        guard let w = watched.removeValue(forKey: id) else { return }
        lock.withLock {
            armed[id] = nil
            cancelled.append(w.onCancel)
        }
        wake()
    }

    /// With the pipe full there is a call waiting to be read already.
    private func wake() { var b: UInt8 = 0; _ = write(ends[1], &b, 1) }

    private func ready(_ id: UInt64) {
        // Suspended or cancelled since. Waited for again already, it was also
        // resumed since, and that wait has the word.
        guard let w = watched[id], w.isOn, lock.withLock({ armed[id] == nil }) else { return }
        w.onEvent()
        guard watched[id]?.isOn == true else { return }
        lock.withLock { armed[id] = (w.fd, w.events) }
        wake()
    }

    private func run() {
        var drain = [UInt8](repeating: 0, count: 256)
        while true {
            let (all, gone) = lock.withLock { () -> ([(id: UInt64, fd: Int32, events: Int16)], [() -> Void]) in
                defer { cancelled = [] }
                return (armed.map { ($0.key, $0.value.fd, $0.value.events) }, cancelled)
            }
            // This thread is past the wait that had them.
            if !gone.isEmpty { DispatchQueue.main.async { gone.forEach { $0() } } }
            // Each once, though it may be read and written: poll takes no more
            // of them than there may be open files.
            var wanted = [ends[0]: Int16(POLLIN)]
            for w in all { wanted[w.fd, default: 0] |= w.events }
            var fds = wanted.map { pollfd(fd: $0.key, events: $0.value, revents: 0) }
            guard poll(&fds, nfds_t(fds.count), -1) > 0 else {
                if errno != EINTR {
                    log("poll: \(String(cString: strerror(errno)))")
                    usleep(500_000)
                }
                continue
            }
            let said = Dictionary(uniqueKeysWithValues: fds.map { ($0.fd, $0.revents) })
            if said[ends[0]] != 0 { while read(ends[0], &drain, drain.count) == drain.count {} }
            // An end or an error is for whoever waits, whatever they wait for.
            let found = all.filter { said[$0.fd, default: 0] & ($0.events | Int16(POLLHUP | POLLERR | POLLNVAL)) != 0 }.map(\.id)
            guard !found.isEmpty else { continue }
            lock.withLock { found.forEach { armed[$0] = nil } }
            DispatchQueue.main.async { found.forEach(self.ready) }
        }
    }
}
#endif
