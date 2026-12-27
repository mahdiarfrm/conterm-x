import CxCore
import CxSys
import Foundation

private enum Running {
    /// Until each has ended and been collected.
    nonisolated(unsafe) static var all: [ObjectIdentifier: AnyObject] = [:]
}

/// A `cx` that works for the server in a process of its own. What it says are
/// frames of `Say`. It ends when its connection does.
final class ToolProgram<Say: Decodable> {
    var onSay: ((Say) -> Void)?
    /// Once, when it has ended by itself or as asked.
    var onEnd: (() -> Void)?
    let started = Date()
    private let fd: Int32, pid: pid_t
    private let writer: Writer
    private var reader: DispatchSourceRead?
    private var parser = Cx.Parser()
    private var watch: ExitWatch?
    private var isOver = false

    init(_ words: [String], env more: [String: String?] = [:]) throws {
        let env = ProcessInfo.processInfo.environment
        var its = CxTools.basicEnvironment()
        for k in ["CONTERM_STATE_HOME", "CX_INIT", "CX_BLOCK_STRICT"] { its[k] = env[k] }
        its["CX_SOCKET"] = CxSocket.path
        for (k, v) in more { its[k] = v }
        its["PATH"] = (its["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin") + ":" + CxTools.directory
        let words = [CxTools.directory + "/cx"] + words
        var fd: Int32 = -1
        pid = withCStrings(words) { a in withCStrings(its.map { "\($0)=\($1)" }) { e in cx_spawn_piped(words[0], a, e, &fd, nil) } }
        guard pid > 0 else { throw BlockFailure("cannot start \(words[0]): \(String(cString: strerror(errno)))") }
        self.fd = fd
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        writer = Writer(fd: fd)
        let r = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        r.setEventHandler { [weak self] in self?.readable() }
        r.setCancelHandler { sysClose(fd) }
        reader = r
        r.resume()
        watch = ExitWatch(pid) { [weak self] in self?.ended() }
        Running.all[ObjectIdentifier(self)] = self
    }

    func write<T: Encodable>(_ a: T) { if let d = try? Cx.frame(json: a) { writer.write(d) } }

    private func readable() {
        var buf = [UInt8](repeating: 0, count: 65536)
        let n = read(fd, &buf, buf.count)
        if n < 0, errno == EAGAIN || errno == EINTR { return }
        // Its end is told of by the watch; without this the source never rests.
        guard n > 0 else { hangUp(); return }
        parser.push(Data(buf[0..<n]))
        do {
            while let (_, d) = try parser.next() { onSay?(try JSONDecoder().decode(Say.self, from: d)) }
        } catch {
            log("a program of its own said something unreadable")
            sysKill(pid, SIGKILL)
        }
    }
    private func hangUp() {
        writer.cancel()
        reader?.cancel()
        reader = nil
    }
    private func ended() {
        guard !isOver else { return }
        // What it said last may still be unread.
        while reader != nil {
            var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            guard poll(&p, 1, 0) > 0 else { break }
            readable()
        }
        over()
        var s: Int32 = 0
        waitpid(pid, &s, 0)
        onEnd?()
    }
    private func over() {
        isOver = true
        hangUp()
        watch?.cancel()
        Running.all[ObjectIdentifier(self)] = nil
    }

    /// Sees to it that it ends. With something to say it is left to end by
    /// itself.
    func end(saying last: (some Encodable)? = Optional<Int>.none) {
        onSay = nil
        onEnd = nil
        guard !isOver else { return }
        if let last { write(last) } else { shutdown(fd, Int32(SHUT_RDWR)) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            if let self, !isOver { sysKill(pid, SIGKILL) }
        }
    }
    /// At once, before this process becomes another that knows nothing of it.
    func endNow() {
        guard !isOver else { return }
        shutdown(fd, Int32(SHUT_RDWR))
        over()
        var s: Int32 = 0
        for _ in 0..<30 { if waitpid(pid, &s, WNOHANG) != 0 { return }; usleep(10_000) }
        sysKill(pid, SIGKILL)
        waitpid(pid, &s, 0)
    }
}
