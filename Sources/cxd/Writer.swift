import CxCore
import Foundation

/// Non-blocking writes with a queue, so one slow peer never stalls the rest.
final class Writer {
    private let fd: Int32
    private var queue = Data()
    private var source: DispatchSourceWrite?
    private(set) var failed = false
    var onDrain: (() -> Void)?
    /// The same for who answers requests, besides who shows a pane.
    var onRoom: (() -> Void)?
    var pending: Int { queue.count }

    init(fd: Int32) { self.fd = fd }

    func write(_ data: Data) {
        guard !failed else { return }
        if queue.isEmpty {
            let n = push(data)
            if n < data.count { queue = Data(data.dropFirst(n)) }
        } else {
            queue.append(data)
        }
        if !queue.isEmpty && source == nil && !failed { arm() }
    }

    private func push(_ data: Data) -> Int {
        data.withUnsafeBytes { raw in
            var off = 0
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
        let n = push(queue)
        queue = n >= queue.count ? Data() : Data(queue.dropFirst(n))
        if queue.isEmpty || failed { source?.cancel(); source = nil }
        onDrain?()
        onRoom?()
    }

    func cancel() { failed = true; source?.cancel(); source = nil; queue = Data(); onDrain = nil; onRoom = nil }
}
