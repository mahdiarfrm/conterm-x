import CxCore
import Foundation

/// The way to a machine for questions that follow one another. The connection
/// stays for the next one: making it takes several trips there and back, and a
/// question only one. That is a second against a moment for a machine that is
/// reached through a relay.
final class HostLine: @unchecked Sendable {
    private let queue: DispatchQueue
    private let connect: @Sendable () throws -> Int32
    /// How long an idle one is kept, in seconds.
    private let keeps: Double
    /// Idle for longer than this, it is asked whether it is still there: a
    /// machine that fell asleep doesn't say so.
    private let trusts: Double
    // Only on the queue.
    private var fd: Int32 = -1, used = 0.0

    private let lock = NSLock()
    private var isDoubted = false

    init(_ name: String, keeps: Double = 90, trusts: Double = 2, connect: @escaping @Sendable () throws -> Int32) {
        queue = DispatchQueue(label: "conterm.remote.\(name)", qos: .userInitiated)
        self.keeps = keeps; self.trusts = trusts; self.connect = connect
    }
    deinit { if fd >= 0 { close(fd) } }

    /// Its machine was missed: what is open may lead nowhere.
    func doubt() { lock.withLock { isDoubted = true } }

    /// One after the other, in the order they were asked for.
    func ask<T: Sendable>(_ work: @escaping @Sendable (Int32) throws -> T, then: @escaping @Sendable (Result<T, any Error>) -> Void) {
        queue.async { [self] in
            then(Result { try run(work) })
            guard fd >= 0 else { return }
            queue.asyncAfter(deadline: .now() + keeps) { [weak self] in
                guard let self, fd >= 0, Pulse.now - used >= keeps * 0.99 else { return }
                hangUp()
            }
        }
    }

    private func run<T>(_ work: (Int32) throws -> T) throws -> T {
        if lock.withLock({ defer { isDoubted = false }; return isDoubted }) || fd >= 0 && !isThere() { hangUp() }
        if fd < 0 { fd = try connect() }
        // Whatever went wrong, an answer may still come, and it would be taken
        // for that to the next question.
        do {
            let r = try work(fd)
            used = Pulse.now
            return r
        } catch { hangUp(); throw error }
    }

    private func isThere() -> Bool {
        // Nothing is owed on it, so all there can be to read is its end.
        var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        guard poll(&p, 1, 0) == 0 else { return false }
        return Pulse.now - used < trusts || (try? CxSocket.call(fd, .init(op: .ping), timeoutMS: 3000)) != nil
    }

    private func hangUp() {
        guard fd >= 0 else { return }
        close(fd)
        fd = -1
    }
}
