import CxCore
import Foundation

/// The socket of a block's program, lent to a client as a stream: what the
/// client types goes in there, and it is sent what comes out. It stays with the
/// client, so that the server can be replaced as with a terminal; whoever drew
/// the program connects again and is told all of it anew.
final class ProgramSocket {
    private let fd: Int32
    private let writer: Writer
    private var reader: FileWatch?
    private var isHeld = false
    private weak var client: Client?
    /// The program has closed it.
    private let onEnd: () -> Void

    init(_ fd: Int32, for client: Client, onEnd: @escaping () -> Void) {
        self.fd = fd; self.client = client; self.onEnd = onEnd
        _ = fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK)
        writer = Writer(fd: fd)
        client.writer.onDrain = { [weak self] in
            guard let self, isHeld, let c = self.client, c.writer.pending < Pane.lowWater else { return }
            isHeld = false
            reader?.resume()
        }
        let r = watchFile(fd)
        r.setEventHandler { [weak self] in self?.readable() }
        r.setCancelHandler { sysClose(fd) }
        reader = r
        r.resume()
    }
    deinit { close() }

    func close() {
        guard let r = reader else { return }
        reader = nil
        // One that is held can't be let go of.
        if isHeld { r.resume() }
        writer.cancel()
        r.cancel()
    }

    func write(_ d: Data) {
        writer.write(d)
        if writer.failed { end() }
    }
    /// Whether the program has a lot yet to read; `then` is told once it has
    /// less.
    func isFull(_ then: @escaping () -> Void) -> Bool {
        guard writer.pending > Pane.highWater, !writer.failed else { return false }
        writer.onRoom = { [weak self] in
            guard let self, writer.pending < Pane.lowWater || writer.failed else { return }
            writer.onRoom = nil
            then()
        }
        return true
    }

    private static let most = 65536
    private func readable() {
        guard reader != nil, let client else { return }
        var d = Data(count: Self.most)
        let n = d.withUnsafeMutableBytes { read(fd, $0.baseAddress!, Self.most) }
        if n < 0 && (errno == EAGAIN || errno == EINTR) { return }
        guard n > 0 else { return end() }
        client.send(.output, d.prefix(n))
        // The program waits, as it does for a terminal that is slow.
        if client.writer.pending > Pane.highWater, !isHeld { isHeld = true; reader?.suspend() }
    }
    private func end() {
        guard reader != nil else { return }
        close()
        onEnd()
    }
}
