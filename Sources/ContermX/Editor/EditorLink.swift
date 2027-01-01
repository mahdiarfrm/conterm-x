import CxCore
import CxNvim
import Foundation

/// What the model speaks through.
protocol EditorWire: AnyObject {
    func send(_ d: Data)
    /// What was just sent came from the user's hands.
    func typed()
    func resize(_ s: Cx.Size)
    func stop()
    /// Out of sight it has no connection, and gets one once it is back.
    func rest(_ isOut: Bool)
}
extension EditorWire { func rest(_ isOut: Bool) {} }

/// The connection to a Neovim, through the server of the machine it runs on.
///
/// A thread of its own waits for what comes and takes it apart, so that a long
/// answer or a slow network never holds up the window. When the connection is
/// lost while Neovim goes on, it is made again, and whoever listens is told to
/// ask for everything anew.
final class EditorLink: EditorWire, @unchecked Sendable {
    enum Word: Sendable {
        /// There is a connection, and Neovim knows nothing of this side yet.
        case joined
        case said([NvimWire.Said])
        /// How many look at its terminal.
        case viewers(Int)
        /// It no longer answers, or does again.
        case quiet(Bool)
        case lost
        /// Its program has ended, or it can't be drawn: this is why.
        case ended(String?)
    }

    private let pane: UUID, host: String?, here: String
    private let hear: @MainActor (Word) -> Void
    private let lock = NSLock()
    /// These are kept under the lock.
    private var fd: Int32 = -1
    /// The connection from its beginning, when nothing may be sent yet but the
    /// thread already waits for what it says.
    private var opened: Int32 = -1
    private var isStopped = false, isResting = false
    private let back = DispatchSemaphore(value: 0)
    private var size: Cx.Size
    /// The size that the request had.
    private var asked: Cx.Size?
    private var heard: [Word] = []
    /// What is typed goes out in order, and a full socket holds up nobody else.
    private let beat: Beat?
    /// At the first key after the thread has looked.
    private let nudge = Nudge()
    private let out = DispatchQueue(label: "conterm-x.editor.out", qos: .userInteractive)

    /// `here` is the socket of this Mac's server. It goes on until `stop`.
    init(pane: UUID, host: String?, here: String, size: Cx.Size, hear: @escaping @MainActor (Word) -> Void) {
        self.pane = pane; self.host = host; self.here = here; self.size = size; self.hear = hear
        beat = host == nil ? nil : Beat()
        let t = Thread { [self] in run() }
        t.name = "conterm-x.editor"
        t.qualityOfService = .userInteractive
        t.start()
    }

    func send(_ d: Data) { write(.input, d) }
    /// Pages and files for the user go where they typed last. Once in a while is
    /// enough for that.
    func typed() {
        let isNews = lock.withLock { () -> Bool in
            if !waitsForKeys, host != nil { nudge.give() }
            waitsForKeys = true
            guard toldTyping.timeIntervalSinceNow < -2 else { return false }
            toldTyping = Date()
            return true
        }
        if isNews { write(.typed, Data()) }
    }
    private var toldTyping = Date.distantPast
    /// Keys went out since this was last asked. Neovim answers most of them.
    private func hasTyped() -> Bool { lock.withLock { defer { waitsForKeys = false }; return waitsForKeys } }
    private var waitsForKeys = false
    func resize(_ s: Cx.Size) {
        lock.withLock { size = s }
        write(.resize, s.data)
    }
    func stop() {
        lock.withLock {
            isStopped = true
            // Wakes the thread, which closes it.
            if opened >= 0 { shutdown(opened, Int32(SHUT_RDWR)) }
            if isResting { back.signal() }
        }
    }
    func rest(_ isOut: Bool) {
        lock.withLock {
            guard isResting != isOut, !isStopped else { return }
            isResting = isOut
            if !isOut { back.signal() } else if opened >= 0 { shutdown(opened, Int32(SHUT_RDWR)) }
        }
    }

    private func write(_ kind: Cx.Kind, _ d: Data) { write(Cx.frame(kind, d)) }
    private func write(_ frame: Data) {
        out.async { [self] in
            let to = lock.withLock { fd }
            // One that is gone is seen by who reads it.
            if to >= 0 { _ = CxSocket.writeAll(to, frame) }
        }
    }

    // MARK: The thread

    private func run() {
        var failures = 0
        while !lock.withLock({ isStopped }) {
            while lock.withLock({ isResting && !isStopped }) { back.wait() }
            do {
                guard let new = try open() else { throw CxSocket.Failure("") }
                // What is being sent has to end before the number of the descriptor
                // can be another's. Where nobody takes it, only this ends it.
                defer { lock.withLock { fd = -1; opened = -1 }; shutdown(new, Int32(SHUT_RDWR)); out.sync {}; close(new) }
                guard lock.withLock({ if !isStopped, !isResting { opened = new }; return !isStopped }) else { return }
                // Put out of sight while it connected.
                if lock.withLock({ opened < 0 }) { continue }
                let began = Date()
                try follow(new)
                if began.timeIntervalSinceNow < -5 { failures = 0 }
            } catch let e as End { return say(.ended(e.why)) } catch {}
            guard !lock.withLock({ isStopped }) else { return }
            // What is on it stays as it is, and nobody is told.
            if lock.withLock({ isResting }) { isJoined = false; failures = 0; continue }
            failures += 1
            // The server here makes way for a new one within a second or two.
            // Another machine may be away for as long as it likes.
            if host == nil, failures > 25 { return say(.ended("the server is gone")) }
            if isJoined { say(.lost) }
            isJoined = false
            if let host, let beat {
                beat.wait(failures <= 10 ? 1 : Double(CxRemote.retryDelay(after: failures - 10, to: host)), or: nudge)
                _ = hasTyped()
            } else { Thread.sleep(forTimeInterval: 0.2) }
        }
    }
    /// The window was told that it is there. For the thread alone.
    private var isJoined = false
    /// There is no use in trying again.
    private struct End: Error { var why: String? }

    /// A connection with the program's own socket at its end.
    private func open() throws -> Int32? {
        let new: Int32?
        if let host { new = try CxRemote.connect(host, unattended: true, timeout: 5) } else { new = try CxSocket.connect(here) }
        guard let new else { return nil }
        var r = Cx.Request(op: .attach, id: pane.uuidString)
        r.stream = Self.stream
        r.size = lock.withLock { asked = size; return size }
        r.existingOnly = true
        // Asked at once, the server says that it is there even while it takes nothing.
        guard let d = try? Cx.frame(json: r), CxSocket.writeAll(new, host == nil ? d : d + Pulse.question) else { close(new); return nil }
        return new
    }
    static let stream = "nvim"

    private func follow(_ fd: Int32) throws {
        var frames = Cx.Parser(), words = NvimWire.Reader()
        var buffer = [UInt8](repeating: 0, count: 1 << 16), pulse = Pulse(), hasJoined = false
        while true {
            // The server here can't get lost without a word.
            let n = if let beat {
                pulse.receive(from: fd, beat, nudge, into: &buffer, typed: hasTyped, ask: { write(Pulse.question) }, quiet: { say(.quiet($0)) })
            } else { read(fd, &buffer, buffer.count) }
            if n < 0, errno == EINTR { continue }
            guard n > 0 else { return }
            frames.push(Data(buffer[0..<n]))
            while let (kind, d) = try frames.next() {
                switch kind {
                case .output:
                    do { let said = try words.push(d); if !said.isEmpty { say(.said(said)) } } catch { throw End(why: "it doesn't speak Neovim's language") }
                case .viewers where d.count >= 4: say(.viewers(Int(d.withUnsafeBytes { Int32(littleEndian: $0.loadUnaligned(as: Int32.self)) })))
                case .exit: throw End(why: nil)
                case .json:
                    let r = try JSONDecoder().decode(Cx.Reply.self, from: d)
                    guard r.ok else { throw End(why: r.error ?? "refused") }
                    // Those after the first only say that it is there.
                    guard !hasJoined else { continue }
                    hasJoined = true
                    let isWanted = lock.withLock { () -> Bool in
                        if isStopped { return false }
                        self.fd = fd
                        return true
                    }
                    guard isWanted else { return }
                    // Another one meanwhile had nowhere to go.
                    if let s = lock.withLock({ size == asked ? nil : size }) { write(.resize, s.data) }
                    isJoined = true
                    say(.joined)
                default: break
                }
            }
        }
    }

    /// Everything that has come by the time the window has a moment is dealt
    /// with in one go.
    private func say(_ w: Word) {
        let isFirst = lock.withLock { () -> Bool in
            heard.append(w)
            return heard.count == 1
        }
        guard isFirst else { return }
        DispatchQueue.main.async { [self] in
            let (all, isOver) = lock.withLock { () -> ([Word], Bool) in
                defer { heard = [] }
                return (heard, isStopped)
            }
            guard !isOver else { return }
            MainActor.assumeIsolated { for w in all { hear(w) } }
        }
    }
}
