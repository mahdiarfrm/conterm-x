import CxCore
import Foundation

/// The app's ear at the server: panes placed from the command line, requests
/// to show something, and what agents report, on screen or not.
@MainActor
final class ServerEvents {
    static let shared = ServerEvents()
    var onEvent: ((Cx.Event) -> Void)?
    /// Events may have been missed before this.
    var onConnect: (() -> Void)?

    private var source: DispatchSourceRead?
    private var parser = Cx.Parser()
    private var retry: Timer?

    func start() {
        guard CxServer.toolPath != nil, source == nil, retry == nil else { return }
        connect()
        if source == nil { lookAgain() }
    }

    /// The server leaves when it has nothing to do and comes back with the next
    /// pane, so a lost connection is looked for again. While there is one, no
    /// timer runs.
    private func lookAgain() {
        guard retry == nil else { return }
        let t = Timer(timeInterval: 2, repeats: true) { _ in
            MainActor.assumeIsolated { ServerEvents.shared.connect() }
        }
        t.tolerance = 1
        RunLoop.main.add(t, forMode: .common)
        retry = t
    }

    private func connect() {
        guard source == nil, let fd = try? CxSocket.connect(CxServer.socketPath) else { return }
        var r = Cx.Request(op: .watch)
        r.label = "app"
        r.others = true
        r.work = true
        r.tools = true
        r.sites = true
        guard let frame = try? Cx.frame(json: r), CxSocket.writeAll(fd, frame) else { close(fd); return }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        parser = Cx.Parser()
        let s = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        s.setEventHandler { MainActor.assumeIsolated { ServerEvents.shared.readable(fd) } }
        s.setCancelHandler { close(fd) }
        source = s
        s.resume()
        retry?.invalidate()
        retry = nil
        onConnect?()
    }

    private func readable(_ fd: Int32) {
        var buf = [UInt8](repeating: 0, count: 65536)
        let n = read(fd, &buf, buf.count)
        if n < 0 && (errno == EAGAIN || errno == EINTR) { return }
        guard n > 0 else { return drop() }
        parser.push(Data(buf[0..<n]))
        do {
            while let (kind, payload) = try parser.next() {
                // An event from a newer server may be one this app doesn't know.
                guard kind == .event, let e = try? JSONDecoder().decode(Cx.Event.self, from: payload) else { continue }
                onEvent?(e)
            }
        } catch { drop() }
    }

    private func drop() {
        source?.cancel()
        source = nil
        lookAgain()
    }
}
