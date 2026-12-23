import CxCore
import CxSys
import Foundation

/// Connections that carry a program's input and output, or a TCP one's, each
/// on threads of its own: a slow disk or peer holds up nobody else.
enum Streams {
    /// Runs a line of `sh`, its stdin and stdout joined to the stream; the
    /// reply at the end has its status and what it said on stderr.
    static func pipe(_ s: CxStream, _ line: String, env: [String: String], then: @escaping @Sendable () -> Void) {
        let p = Process(), stdin = Pipe(), out = Pipe(), err = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", line]
        p.environment = env
        p.currentDirectoryURL = URL(fileURLWithPath: env["HOME"] ?? NSHomeDirectory())
        p.standardInput = stdin; p.standardOutput = out; p.standardError = err
        do { try p.run() } catch {
            s.send(Cx.Reply(ok: false, error: "\(error.localizedDescription)"))
            sysClose(s.fd); then(); return
        }
        s.send(Cx.Reply(ok: true))
        let input = stdin.fileHandleForWriting
        Thread.detachNewThread {
            let r = s.drain(to: input.fileDescriptor)
            try? input.close()
            // Hung up: nobody is there for the rest.
            if !r.ended { p.terminate() }
            // Past its end nothing more is sent; a hang-up still has to be seen.
            else { while s.next() != nil {}; if p.isRunning { p.terminate() } }
        }
        Thread.detachNewThread {
            let said = Box()
            let e = Thread { said.data = err.fileHandleForReading.readDataToEndOfFile(); said.done.signal() }
            e.start()
            s.pour(from: out.fileHandleForReading.fileDescriptor)
            p.waitUntilExit()
            _ = said.done.wait(timeout: .now() + 1)
            var r = Cx.Reply(ok: true)
            r.exitCode = p.terminationReason == .exit ? p.terminationStatus : 128 + p.terminationStatus
            r.text = String(decoding: said.data.suffix(4000), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            s.send(r)
            shutdown(s.fd, Int32(SHUT_RDWR))
            // The reading thread is out of it by now or in a moment.
            usleep(50_000)
            sysClose(s.fd)
            then()
        }
    }
    private final class Box: @unchecked Sendable { var data = Data(); let done = DispatchSemaphore(value: 0) }

    /// Joins the stream to a TCP port as seen from this machine.
    static func dial(_ s: CxStream, _ host: String, _ port: UInt16, then: @escaping @Sendable () -> Void) {
        Thread.detachNewThread {
            let fd = cx_tcp_connect(host, port, 10_000)
            if fd < 0 {
                s.send(Cx.Reply(ok: false, error: "\(host):\(port): \(String(cString: strerror(errno)))"))
                sysClose(s.fd)
            } else {
                s.send(Cx.Reply(ok: true))
                s.join(fd)
            }
            then()
        }
    }
}

/// A port of this machine lent to a client: each connection to it is told to
/// the client, which answers with a stream of its own to be joined to it.
final class Lent {
    private let source: DispatchSourceRead
    let port: UInt16
    private var waiting: [String: Int32] = [:]

    init(port: UInt16, tell: @escaping (String) -> Void) throws {
        let fd = cx_tcp_listen("127.0.0.1", port)
        guard fd >= 0 else { throw CxSocket.Failure("port \(port): \(String(cString: strerror(errno)))") }
        self.port = cx_tcp_port(fd)
        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        source.setCancelHandler { sysClose(fd) }
        source.setEventHandler { [weak self] in
            let c = sysAccept(fd)
            guard c >= 0, let self else { return }
            _ = fcntl(c, F_SETFD, FD_CLOEXEC)
            cx_tcp_tune(c)
            let id = UUID().uuidString
            self.waiting[id] = c
            tell(id)
            DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
                if let c = self?.waiting.removeValue(forKey: id) { sysClose(c) }
            }
        }
        source.resume()
    }
    func take(_ id: String) -> Int32? { waiting.removeValue(forKey: id) }
    func stop() { source.cancel(); for c in waiting.values { sysClose(c) }; waiting = [:] }
}
