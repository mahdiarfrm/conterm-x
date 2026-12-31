import CxCore
import CxSys
import Foundation

/// A SOCKS proxy for the pages that the app shows of another machine: what they
/// load is fetched there, as if the browser ran there. Its port can be reached
/// by everyone who uses this computer, so it wants the key that only the app
/// has. `cx -S HOST forward --pages`, with the key in `CX_PAGES_KEY`.
func forwardPages(of there: String) throws -> Never {
    guard let key = ProcessInfo.processInfo.environment["CX_PAGES_KEY"], (16...255).contains(key.utf8.count) else { fail("that is for the app", 64) }
    guard try ask(.init(op: .ping), timeout: 15).ok else { fail("no answer") }
    let listener = cx_tcp_listen("127.0.0.1", 0)
    guard listener >= 0 else { fail(String(cString: strerror(errno))) }
    print("socks5://127.0.0.1:\(cx_tcp_port(listener))")
    fflush(stdout)
    endWithTheApp()
    // A page can ask for as many as it likes.
    let room = DispatchSemaphore(value: 64)
    while true {
        let c = sysAccept(listener)
        guard c >= 0 else { if errno == EINTR || errno == ECONNABORTED { continue }; fail(String(cString: strerror(errno))) }
        _ = fcntl(c, F_SETFD, FD_CLOEXEC)
        cx_tcp_tune(c)
        Thread.detachNewThread {
            guard let (name, port) = SocksCall.read(c, key: key) else { close(c); return }
            guard room.wait(timeout: .now() + 20) == .success else { SocksCall.answer(c, false); close(c); return }
            defer { room.signal() }
            var r = Cx.Request(op: .dial)
            r.text = name; r.port = port
            do {
                let s = try CxStream.open(CxRemote.connect(there, unattended: true), r)
                SocksCall.answer(c, true)
                s.join(c)
            } catch {
                SocksCall.answer(c, false)
                close(c)
            }
        }
    }
}

/// The app ends what it has started on quitting. After a crash it can't, and a
/// port would stay taken.
func endWithTheApp() {
    guard ProcessInfo.processInfo.environment["CX_FOR_APP"] != nil else { return }
    Thread.detachNewThread { while getppid() != 1 { sleep(1) }; exit(0) }
}

/// The part of SOCKS 5 (RFC 1928 and 1929) that a browser speaks.
private enum SocksCall {
    /// Where somebody with the key wants to go.
    static func read(_ c: Int32, key: String) -> (String, UInt16)? {
        func take(_ n: Int) -> [UInt8]? {
            var b = [UInt8](repeating: 0, count: n), at = 0
            while at < n {
                let r = b.withUnsafeMutableBytes { sysRead(c, $0.baseAddress! + at, n - at) }
                if r < 0 && errno == EINTR { continue }
                guard r > 0 else { return nil }
                at += r
            }
            return b
        }
        func say(_ b: [UInt8]) -> Bool { CxSocket.writeAll(c, Data(b)) }
        guard let head = take(2), head[0] == 5, let ways = take(Int(head[1])) else { return nil }
        guard ways.contains(2) else { _ = say([5, 0xff]); return nil }
        guard say([5, 2]), let user = take(2), user[0] == 1, take(Int(user[1])) != nil, let size = take(1), let word = take(Int(size[0])) else { return nil }
        guard word.elementsEqual(key.utf8) else { _ = say([1, 1]); return nil }
        guard say([1, 0]), let call = take(4), call[0] == 5, call[1] == 1 else { return nil }
        let name: String?
        switch call[3] {
        case 1: name = take(4).map { $0.map(String.init).joined(separator: ".") }
        case 3: name = take(1).flatMap { take(Int($0[0])) }.flatMap { String(bytes: $0, encoding: .utf8) }
        case 4: name = take(16).map { b in stride(from: 0, to: 16, by: 2).map { String(UInt16(b[$0]) << 8 | UInt16(b[$0 + 1]), radix: 16) }.joined(separator: ":") }
        default: name = nil
        }
        guard var name, !name.isEmpty, let p = take(2) else { return nil }
        // Every such name is the machine itself, which not every system knows.
        if name.lowercased().hasSuffix(".localhost") { name = "localhost" }
        return (name, UInt16(p[0]) << 8 | UInt16(p[1]))
    }
    static func answer(_ c: Int32, _ isThere: Bool) { _ = CxSocket.writeAll(c, Data([5, isThere ? 0 : 5, 0, 1, 0, 0, 0, 0, 0, 0])) }
}
