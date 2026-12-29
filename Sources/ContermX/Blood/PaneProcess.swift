import CxSys
import Darwin
import Foundation

/// The program of a pane, on a terminal device of its own.
///
/// It is read on a queue of the pane's and handed over on the main thread, a piece at a time and
/// never faster than it is taken: beyond `most` waiting bytes the program has to wait as well.
final class PaneProcess: @unchecked Sendable {
    private static let most = 256 << 10

    let pid: pid_t
    private let fd: Int32
    private let queue = DispatchQueue(label: "app.conterm.pane.read", qos: .userInteractive)
    private let writing = DispatchQueue(label: "app.conterm.pane.write", qos: .userInteractive)
    private var source: DispatchSourceRead!
    private var exit: DispatchSourceProcess!

    private let lock = NSLock()
    // Under the lock.
    private var waiting: [UInt8] = []
    private var isHandingOver = false
    private var isPaused = false
    /// A suspended source has to go on before it may be cancelled.
    private var suspensions = 0
    private var hasEnded = false
    private var isClosed = false

    @MainActor private var onOutput: ((UnsafeRawBufferPointer) -> Void)?
    @MainActor private var onEnd: (() -> Void)?

    /// Nil when it couldn't be started, with the reason in errno.
    @MainActor
    init?(_ words: [String], path: String, environment: [String: String], folder: String?, columns: Int, rows: Int, pixels: (Int, Int),
          onOutput: @escaping (UnsafeRawBufferPointer) -> Void, onEnd: @escaping () -> Void) {
        var out: Int32 = -1
        var argv: [UnsafeMutablePointer<CChar>?] = words.map { strdup($0) } + [nil]
        var envp: [UnsafeMutablePointer<CChar>?] = environment.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { (argv + envp).forEach { free($0) } }
        pid = cx_spawn_pty(path, &argv, &envp, folder, NSHomeDirectory(), UInt16(clamping: columns), UInt16(clamping: rows),
                           UInt16(clamping: pixels.0), UInt16(clamping: pixels.1), &out)
        fd = out
        guard pid > 0 else { return nil }
        self.onOutput = onOutput
        self.onEnd = onEnd
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        listen()
    }

    /// Apart from `init`, whose closures would belong on the main thread.
    private nonisolated func listen() {
        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        source.setEventHandler { [weak self] in self?.read() }
        let fd = fd
        // After the last write that was under way.
        source.setCancelHandler { [writing] in writing.async { Darwin.close(fd) } }
        exit = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: queue)
        // Holds on to this until then, for the child to be taken off the system's list.
        exit.setEventHandler { self.ended() }
        source.resume()
        exit.resume()
    }

    // MARK: Out of the program

    private func read() {
        var piece = [UInt8](repeating: 0, count: 64 << 10)
        while true {
            let n = piece.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            if n < 0, errno == EINTR { continue }
            guard n > 0 else {
                // Without anyone on the other side it would be readable forever.
                if n == 0 || errno != EAGAIN { lock.withLock { suspensions += 1; source.suspend() } }
                return
            }
            lock.lock()
            waiting.append(contentsOf: piece[..<n])
            let isFull = waiting.count >= Self.most && !hasEnded
            if isFull { isPaused = true; suspensions += 1; source.suspend() }
            lock.unlock()
            handOver()
            if isFull { return }
        }
    }

    private func handOver() {
        lock.lock()
        let isNeeded = !isHandingOver
        isHandingOver = true
        lock.unlock()
        if isNeeded { DispatchQueue.main.async { MainActor.assumeIsolated { self.give() } } }
    }

    @MainActor private func give() {
        lock.lock()
        isHandingOver = false
        let bytes = waiting
        waiting = []
        let isOver = hasEnded
        if isPaused { isPaused = false; suspensions -= 1; source.resume() }
        lock.unlock()
        if !bytes.isEmpty { bytes.withUnsafeBytes { onOutput?($0) } }
        if isOver, let end = onEnd { onEnd = nil; end() }
    }

    private func ended() {
        var status: Int32 = 0
        waitpid(pid, &status, 0)
        lock.lock()
        hasEnded = true
        lock.unlock()
        // What it printed last comes before the end.
        if !lock.withLock({ isClosed }) { read() }
        handOver()
        exit.cancel()
    }

    // MARK: Into it

    /// In order, without ever holding up the caller.
    func write(_ bytes: [UInt8]) {
        guard !bytes.isEmpty else { return }
        writing.async { [self] in
            guard !isGone else { return }
            var from = 0
            while from < bytes.count {
                let n = bytes[from...].withUnsafeBytes { Darwin.write(fd, $0.baseAddress, $0.count) }
                if n > 0 { from += n; continue }
                if n < 0, errno == EINTR { continue }
                guard n < 0, errno == EAGAIN, !isGone else { return }
                var p = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
                _ = poll(&p, 1, 250)
            }
        }
    }

    private var isGone: Bool { lock.withLock { isClosed || hasEnded } }

    func resize(columns: Int, rows: Int, pixels: (Int, Int)) {
        guard !isGone else { return }
        _ = cx_set_winsize(fd, UInt16(clamping: columns), UInt16(clamping: rows), UInt16(clamping: pixels.0), UInt16(clamping: pixels.1))
    }

    var hasExited: Bool { lock.withLock { hasEnded } }

    /// Of what has the terminal now, a shell or what runs in it.
    var foregroundName: String? {
        guard !isGone else { return nil }
        let group = tcgetpgrp(fd)
        var name = [CChar](repeating: 0, count: 64)
        guard group > 0, proc_name(group, &name, UInt32(name.count)) > 0 else { return nil }
        return String(decoding: name.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    /// Hangs up, as closing a terminal does.
    @MainActor
    func close() {
        onOutput = nil
        onEnd = nil
        lock.lock()
        let was = isClosed
        isClosed = true
        let left = suspensions
        suspensions = 0
        isPaused = false
        let isRunning = !hasEnded
        lock.unlock()
        guard !was else { return }
        for _ in 0..<left { source.resume() }
        if isRunning { kill(-pid, SIGHUP) }
        source.cancel()
    }
}
