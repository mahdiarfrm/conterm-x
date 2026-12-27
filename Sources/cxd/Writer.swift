import CxCore
import Foundation

/// Non-blocking writes with a queue, so one slow peer never stalls the rest.
final class Writer {
    private let fd: Int32
    /// In pieces, since a file descriptor takes a little at a time and moving
    /// all of the rest up each time would cost more than sending it.
    private var queue: [Data] = []
    private var first = 0
    /// How much of the first piece has gone.
    private var gone = 0
    private var source: DispatchSourceWrite?
    private(set) var failed = false
    var onDrain: (() -> Void)?
    /// The same for who answers requests, besides who shows a pane.
    var onRoom: (() -> Void)?
    private(set) var pending = 0

    init(fd: Int32) { self.fd = fd }

    func write(_ data: Data) {
        guard !failed else { return }
        var n = 0
        if pending == 0 {
            n = push(data, from: 0)
            guard n < data.count, !failed else { return }
            queue = []; first = 0; gone = n
        }
        queue.append(data)
        pending += data.count - n
        if source == nil && !failed { arm() }
    }

    /// How far it got.
    private func push(_ data: Data, from: Int) -> Int {
        data.withUnsafeBytes { raw in
            var off = from
            while off < raw.count {
                let n = sysWrite(fd, raw.baseAddress! + off, raw.count - off)
                if n > 0 { off += n } else if n < 0 && errno == EINTR { continue } else {
                    if n < 0 && errno != EAGAIN { failed = true }
                    break
                }
            }
            return off
        }
    }

    private func arm() {
        let s = DispatchSource.makeWriteSource(fileDescriptor: fd, queue: .main)
        s.setEventHandler { [weak self] in self?.flush() }
        source = s
        s.resume()
    }

    private func flush() {
        while first < queue.count {
            let n = push(queue[first], from: gone)
            pending -= n - gone
            gone = n
            guard n == queue[first].count else { break }
            queue[first] = Data()
            first += 1
            gone = 0
        }
        if first == queue.count { queue = []; first = 0 } else if first > 1024 { queue.removeFirst(first); first = 0 }
        if pending == 0 || failed { source?.cancel(); source = nil }
        onDrain?()
        onRoom?()
    }

    func cancel() { failed = true; source?.cancel(); source = nil; queue = []; pending = 0; onDrain = nil; onRoom = nil }
}
