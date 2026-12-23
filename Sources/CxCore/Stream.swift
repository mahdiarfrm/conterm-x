import Foundation

/// Bytes both ways over a connection to a server, each way with its own end:
/// what copying files and forwarding ports are made of. Framed like the rest,
/// so it passes through ssh and Tailscale alike. An empty frame is the end of
/// that direction. Every call blocks; the other side being slow is what slows
/// the sender down.
public final class CxStream: @unchecked Sendable {
    public let fd: Int32
    private var parser: Cx.Parser
    private let sends: Cx.Kind, takes: Cx.Kind
    private let lock = NSLock()

    /// `parser` holds what was read past the reply already.
    public init(_ fd: Int32, parser: Cx.Parser = .init(), server: Bool) {
        self.fd = fd
        self.parser = parser
        sends = server ? .output : .input
        takes = server ? .input : .output
        // A socket served by the main queue doesn't block; this one has to.
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) & ~O_NONBLOCK)
    }

    public func send(_ d: Data) -> Bool { write(Cx.frame(sends, d)) }
    public func send(_ r: Cx.Reply) { if let d = try? Cx.frame(json: r) { _ = write(d) } }
    private func write(_ d: Data) -> Bool { lock.withLock { CxSocket.writeAll(fd, d) } }

    /// Sends all of `from`, then the end.
    @discardableResult public func pour(from: Int32, _ each: (Int) -> Void = { _ in }) -> Bool {
        var buf = [UInt8](repeating: 0, count: 1 << 17)
        while true {
            let n = read(from, &buf, buf.count)
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { return send(Data()) && n == 0 }
            guard send(Data(buf[0..<n])) else { return false }
            each(n)
        }
    }

    /// Writes what comes to `to` until its end. The reply, when that came
    /// instead; nil with `false` when the connection was lost.
    public func drain(to: Int32, _ each: (Int) -> Void = { _ in }) -> (ended: Bool, reply: Cx.Reply?) {
        var taking = true
        while let (kind, payload) = next() {
            if kind == .json { return (true, try? JSONDecoder().decode(Cx.Reply.self, from: payload)) }
            guard kind == takes else { continue }
            if payload.isEmpty { return (true, nil) }
            // The receiver may have closed; what follows still has to be read.
            if taking { taking = CxSocket.writeAll(to, payload) }
            each(payload.count)
        }
        return (false, nil)
    }

    public func next() -> (Cx.Kind, Data)? {
        var buf = [UInt8](repeating: 0, count: 1 << 17)
        while true {
            guard let got = try? parser.next() as (Cx.Kind, Data)?? else { return nil }
            if let got { return got }
            let n = read(fd, &buf, buf.count)
            if n < 0 && errno == EINTR { continue }
            guard n > 0 else { return nil }
            parser.push(Data(buf[0..<n]))
        }
    }

    /// Asks for a stream and waits for the yes.
    public static func open(_ fd: Int32, _ r: Cx.Request) throws -> CxStream {
        let s = CxStream(fd, server: false)
        guard CxSocket.writeAll(fd, try Cx.frame(json: r)), let (kind, payload) = s.next(), kind == .json else {
            close(fd)
            throw CxSocket.Failure("the connection was closed")
        }
        let reply = try JSONDecoder().decode(Cx.Reply.self, from: payload)
        guard reply.ok else {
            close(fd)
            throw CxSocket.Failure(reply.error == "unreadable request" ? "that machine has an older Conterm X" : reply.error ?? "refused")
        }
        return s
    }

    /// Joins a socket to the stream until both ways have ended, then closes both.
    public func join(_ socket: Int32) {
        let up = Thread { [self] in
            pour(from: socket)
            half.signal()
        }
        up.start()
        let r = drain(to: socket)
        // Lost, not ended: nothing will come to unblock the other half.
        shutdown(socket, r.ended ? Int32(SHUT_WR) : Int32(SHUT_RDWR))
        half.wait()
        close(socket)
        close(fd)
    }
    private let half = DispatchSemaphore(value: 0)
}
