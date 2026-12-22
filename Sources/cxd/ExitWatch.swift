import Foundation

/// Calls back on the main queue, once, when a child has ended. Collecting its
/// status is left to the owner.
final class ExitWatch {
    #if canImport(Darwin)
    private let source: DispatchSourceProcess

    init(_ pid: pid_t, _ ended: @escaping () -> Void) {
        source = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: .main)
        source.setEventHandler(handler: ended)
        source.resume()
    }

    func cancel() { source.cancel() }
    #else
    // One signal may stand for several children, so each looks after its own.
    private static let signals: DispatchSourceSignal = {
        let s = DispatchSource.makeSignalSource(signal: SIGCHLD, queue: .main)
        s.setEventHandler { for w in waiting.values { w.look() } }
        s.resume()
        return s
    }()
    nonisolated(unsafe) private static var waiting: [pid_t: ExitWatch] = [:]

    private let pid: pid_t
    private let ended: () -> Void

    init(_ pid: pid_t, _ ended: @escaping () -> Void) {
        self.pid = pid
        self.ended = ended
        _ = Self.signals
        Self.waiting[pid] = self
        // It may have ended before anyone listened.
        DispatchQueue.main.async { [weak self] in self?.look() }
    }

    private func look() {
        var info = siginfo_t()
        // WNOWAIT: only a look. The number stays taken until the owner waits.
        guard Self.waiting[pid] === self, waitid(P_PID, id_t(pid), &info, WEXITED | WNOHANG | WNOWAIT) == 0,
              info.si_signo == SIGCHLD else { return }
        cancel()
        ended()
    }

    func cancel() { if Self.waiting[pid] === self { Self.waiting[pid] = nil } }
    #endif
}
