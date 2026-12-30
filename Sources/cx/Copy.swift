import CxCore
import CxSys
import Foundation

/// The connection went, not the copy: what has arrived stays, to go on from.
struct Lost: Error, CustomStringConvertible { var description = "the connection was lost" }
/// The user wants it paused or stopped.
private struct Halted: Error {}

/// Runs a line of `sh` at a place, its input and output joined to a stream.
final class Far {
    let stream: CxStream
    init(_ host: String?, _ line: String) throws {
        var r = Cx.Request(op: .pipe)
        r.text = line
        let fd = try connection(to: host)
        // A machine that goes to sleep just now would never answer.
        var wait = timeval(tv_sec: 30, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
        stream = try CxStream.open(fd, r)
        wait.tv_sec = 0
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
    }
    /// Runs a line to its end with nothing to read: its status and output.
    static func output(_ host: String?, _ line: String) throws -> (Int32, String) {
        let s = try Far(host, line + "\n").stream
        _ = s.send(Data())
        var all = Data()
        while let (kind, d) = s.next() {
            if kind == .json { return (try JSONDecoder().decode(Cx.Reply.self, from: d).exitCode ?? -1, String(decoding: all, as: UTF8.self)) }
            all += d
            guard all.count <= most else { throw CxSocket.Failure("the other machine answers with too much") }
        }
        throw Lost()
    }
    /// The names in the largest folders come to less.
    static let most = 256 << 20
    /// The reply at the end, checked.
    static func check(_ r: Cx.Reply?) throws {
        guard let r else { throw Lost() }
        guard r.ok, r.exitCode ?? 0 == 0 else { throw CxSocket.Failure(r.text.flatMap { $0.isEmpty ? nil : plain($0) } ?? r.error ?? "it failed there") }
    }
    /// Without the place in our own script that a shell puts before it.
    static func plain(_ s: String) -> String {
        s.replacingOccurrences(of: #"(?m)^(/bin/)?(sh|dash|bash): (line )?\d+: (cd: )?"#, with: "", options: .regularExpression)
    }
}

/// What the user wants, and the connections to cut for it.
private final class Control: @unchecked Sendable {
    enum Wish { case run, pause, stop }
    private let lock = NSCondition()
    private var wish = Wish.run, open: [ObjectIdentifier: CxStream] = [:], isHolding = false, wasHeld = false
    /// When something last came through, and why the streams were cut if not by
    /// the user.
    private var moved = Date(), cutFor: String?
    var onChange: (Wish) -> Void = { _ in }

    var now: Wish { lock.withLock { wish } }
    func want(_ w: Wish) {
        let isNew = lock.withLock {
            guard wish != w, wish != .stop else { return false }
            wish = w
            // Nothing is read past this point, so nothing more is sent. A
            // folder's stream can't be taken up again in the middle and is
            // only held.
            if w == .stop || w == .pause && !isHolding { for s in open.values { shutdown(s.fd, Int32(SHUT_RDWR)) } }
            lock.broadcast()
            return true
        }
        if isNew { onChange(w) }
    }
    /// Gives up after a week: a part of something nobody asks for any more.
    func waitToRun() {
        lock.withLock {
            let end = Date(timeIntervalSinceNow: 7 * 86400)
            while wish == .pause { if !lock.wait(until: end) { wish = .stop } }
        }
    }
    func check() throws { if now != .run { throw Halted() } }

    /// Streams that are cut when it is paused, or with `held` only when stopped.
    func with<T>(_ streams: [CxStream], held: Bool = false, _ f: () throws -> T) throws -> T {
        try lock.withLock {
            guard wish == .run else { throw Halted() }
            for s in streams { open[ObjectIdentifier(s)] = s }
            isHolding = held
            moved = Date()
        }
        defer {
            lock.withLock { for s in streams { open[ObjectIdentifier(s)] = nil }; isHolding = false }
            for s in streams { close(s.fd) }
        }
        do { return try f() } catch {
            try check()
            if let why = lock.withLock({ defer { cutFor = nil }; return cutFor }) { throw Lost(description: why) }
            throw error
        }
    }
    /// Between two pieces.
    func pass() throws {
        try lock.withLock {
            while wish == .pause, isHolding { wasHeld = true; lock.wait() }
            guard wish == .run else { throw Halted() }
            moved = Date()
        }
    }
    /// For how long nothing has come through that should have.
    var stalled: Double? { lock.withLock { open.isEmpty || wish != .run ? nil : -moved.timeIntervalSinceNow } }
    func cut(_ why: String) {
        lock.withLock {
            guard wish == .run, !open.isEmpty else { return }
            cutFor = why
            for s in open.values { shutdown(s.fd, Int32(SHUT_RDWR)) }
        }
    }
    /// Whether it was held since this was last asked: the connection may not
    /// have lived through that, which is no reason to stop.
    func takeHeld() -> Bool { lock.withLock { defer { wasHeld = false }; return wasHeld } }
}

/// Tells one server how it goes, and hears from it what the user wants.
private final class Teller: @unchecked Sendable {
    let host: String?, end: Cx.TransferTeller.End
    private let copier: Copier
    private let lock = NSCondition()
    /// `told`: it may have heard of it, whether or not its answer has come.
    private var attached = false, wasAttached = false, told = false, over = false, leaving = false
    private static let me = UUID().uuidString

    init(_ end: Cx.TransferTeller.End, _ host: String?, _ copier: Copier) {
        self.end = end; self.host = host; self.copier = copier
        Thread.detachNewThread { [self] in
            run()
            lock.withLock { over = true; lock.broadcast() }
        }
    }
    var isAttached: Bool { lock.withLock { attached } }
    func waitToAttach(_ s: Double) {
        lock.withLock { let end = Date(timeIntervalSinceNow: s); while !attached, !over, lock.wait(until: end) {} }
    }
    /// Until it has been told the last of it. `atAll`: also if it hasn't heard of
    /// it before, unless it can't be reached.
    func finish(by end: Date, atAll: Bool) {
        lock.withLock {
            leaving = true
            lock.broadcast()
            while !over, told || atAll, lock.wait(until: end) {}
        }
    }

    private func run() {
        var failures = 0
        while true {
            if let fd = try? connect() {
                switch talk(fd) {
                case .done: close(fd); return
                case .lost: failures = 0
                }
                close(fd)
                lock.withLock { attached = false; lock.broadcast() }
            }
            failures += 1
            let pause = host == nil ? 1 : min(60, 5 << min(failures - 1, 4))
            let isLeaving = lock.withLock {
                let end = Date(timeIntervalSinceNow: Double(pause))
                while !leaving, lock.wait(until: end) {}
                return leaving
            }
            // Ctrl-C ends every `ssh` along with it, so the last word may take
            // a connection of its own, for as long as `finish` waits.
            if isLeaving {
                guard lock.withLock({ told }) else { return }
                usleep(200_000)
            }
        }
    }
    private func connect() throws -> Int32 {
        if let host { return try CxRemote.connect(host, unattended: true) }
        guard let fd = try CxSocket.connect() else { throw Lost() }
        return fd
    }

    private enum End { case done, lost }
    private func talk(_ fd: Int32) -> End {
        var parser = Cx.Parser(), buf = [UInt8](repeating: 0, count: 4096), last: Int?
        while true {
            let (t, version) = copier.view(for: end)
            if version != last {
                var r = Cx.Request(op: .transfers)
                r.text = "tell"; r.transfer = t; r.teller = .init(end: end, teller: Self.me)
                guard let d = try? Cx.frame(json: r), CxSocket.writeAll(fd, d) else { return .lost }
                last = version
                lock.withLock { told = true }
            }
            var p = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            // The first answer says whether it is wanted there at all.
            let isAttached = lock.withLock { attached }
            // Sent is not heard: the connection may be on its way out as well.
            if isAttached, !t.isActive { return (try? CxSocket.call(fd, .init(op: .ping), timeoutMS: 2000)) == nil ? .lost : .done }
            if poll(&p, 1, isAttached ? 150 : 10_000) <= 0 { if isAttached { continue }; return .lost }
            let n = read(fd, &buf, buf.count)
            if n < 0, errno == EINTR { continue }
            guard n > 0 else { return .lost }
            parser.push(Data(buf[0..<n]))
            while true {
                let next: (Cx.Kind, Data)?
                // What comes after something unreadable would only pile up.
                do { next = try parser.next() } catch { return .lost }
                guard let (kind, d) = next else { break }
                if kind == .event, let o = try? JSONDecoder().decode(Cx.TransferOrder.self, from: d) { copier.order(o) }
                guard kind == .json, let r = try? JSONDecoder().decode(Cx.Reply.self, from: d) else { continue }
                if r.ok {
                    lock.withLock { attached = true; wasAttached = true; lock.broadcast() }
                } else if r.error == "unreadable request" || !lock.withLock({ wasAttached }) {
                    // Older than this, or it hears of it from us already.
                    copier.isRefused(by: end)
                    return .done
                } else { return .lost }
            }
        }
    }
}

/// `cx cp`: files and folders from one machine to another, or here. What isn't
/// whole yet lies beside its place under a name of its own. Paused, stopped or
/// cut off, it goes on from what has arrived.
final class Copier: @unchecked Sendable {
    /// Of a folder, those from this size on are sent one by one and go on in the
    /// middle. The rest goes as one stream, of which whole files count.
    static let large = Int64(ProcessInfo.processInfo.environment["CX_LARGE_FILE"] ?? "") ?? 32 << 20
    private static let block: Int64 = 65536

    private let lock = NSLock()
    private var transfer: Cx.Transfer, job: Cx.Transfer.Job, version = 0, speed = TransferSpeed(), toldAt = Date.distantPast
    private let sources: [Place], target: Place
    private let control = Control()
    /// Whether it waits for the user when the connection is lost, or ends.
    private let patient: Bool, hidden: Bool, resumed: Bool
    /// More than this isn't copied at all.
    private let most: Int64?
    /// Who is told, which begins on whatever thread there is a reason to.
    private var tellers: [Teller] = []
    private let telling = NSLock()
    private var hasBegun = false
    /// When the first bytes went. Getting through to a machine isn't counted: a
    /// small file would be shown for the time that takes.
    private var moving: Date?
    private let counts = isatty(STDERR_FILENO) == 1
    private var hasLine = false
    /// Where the unfinished part is.
    private var folder: String? { job.folder }
    private var part: String { Cx.Transfer.partName(transfer.id) }

    init(_ job: Cx.Transfer.Job, resuming t: Cx.Transfer? = nil, patient: Bool, hidden: Bool, most: Int64? = nil) {
        self.most = most
        self.job = job; self.patient = patient; self.hidden = hidden
        resumed = t != nil
        sources = job.from.map { Place($0) }
        target = Place(job.to)
        transfer = t ?? .init(name: job.names.count == 1 ? job.names[0] : "\(job.names.count) files")
        let from = Set(sources.compactMap { $0.host.map(CxRemote.display) }).sorted()
        transfer.from = from.isEmpty ? nil : from.joined(separator: ", ")
        transfer.to = target.host.map(CxRemote.display)
        if resumed { transfer.state = .paused; hasBegun = true; control.want(.pause) }
        control.onChange = { [weak self] in self?.wished($0) }
    }

    // MARK: What is told of it

    private let naming = NSLock()
    private lazy var here: String = {
        let r = Cx.Request(op: .server)
        let name = (try? CxSocket.connect()).flatMap { $0 }.flatMap { fd -> String? in
            defer { close(fd) }
            return try? CxSocket.call(fd, r, timeoutMS: 3000).server?.tailnet.name
        }
        return String(SessionLink.here(tailnet: name).prefix { $0 != "." })
    }()

    fileprivate func view(for end: Cx.TransferTeller.End) -> (Cx.Transfer, Int) {
        let name = end == .home ? "" : naming.withLock { here }
        return lock.withLock {
            var t = transfer
            let isHere = end == .to || end == .home && target.host == nil
            t.job = end == .home ? job : nil
            t.part = isHere ? folder.map { ($0 == "/" ? "" : $0) + "/" + part } : nil
            if t.state == .done {
                if isHere { t.paths = job.landed }
                else { t.paths = zip(sources, job.from).filter { end == .home ? $0.0.host == nil : $0.0.host != nil && $0.0.path.hasPrefix("/") }.map(\.0.path) }
            }
            if end == .from { t.from = nil; t.to = t.to ?? name }
            if end == .to { t.to = nil; t.from = t.from ?? name }
            return (t, version)
        }
    }
    private func change(_ f: (inout Cx.Transfer) -> Void) {
        lock.withLock {
            let was = transfer.state
            f(&transfer)
            if transfer.state != was { transfer.changed = Date().timeIntervalSince1970 }
            if transfer.state != .running { speed.rest(); transfer.speed = nil }
            version += 1
        }
        draw()
    }
    private func moved(to n: Int64) {
        let (tells, isSlow) = lock.withLock {
            moving = moving ?? Date()
            transfer.moved = transfer.bytes.map { min(n, $0) } ?? n
            speed.measure(n)
            transfer.speed = speed.value
            guard toldAt.timeIntervalSinceNow < -0.2 else { return (false, false) }
            toldAt = Date()
            version += 1
            return (true, moving!.timeIntervalSinceNow < -0.8 && n != transfer.bytes)
        }
        guard tells else { return }
        if isSlow { startTelling() } else if !target.isAside { startTelling(arrival: true) }
        draw()
    }
    /// Of one that is between two machines, once it takes a while. Of its
    /// `arrival` the machine it goes to hears however quick it is: somebody is
    /// sent something there, and has nothing else to know it by.
    private func startTelling(arrival: Bool = false) {
        guard !hidden, target.host != nil || sources.contains(where: { $0.host != nil }) else { return }
        func tell(_ end: Cx.TransferTeller.End, _ host: String?) {
            if !tellers.contains(where: { $0.end == end && $0.host == host }) { tellers.append(Teller(end, host, self)) }
        }
        telling.withLock {
            if !arrival || target.host == nil { tell(.home, nil) }
            if let t = target.host { tell(.to, t) }
            if !arrival { for h in Set(sources.compactMap(\.host)) where h != target.host { tell(.from, h) } }
        }
    }

    /// Another `cx` has the transfer that this one was started to look after.
    fileprivate func isRefused(by end: Cx.TransferTeller.End) { if resumed, end == .home { _exit(0) } }

    /// The line on a terminal.
    private func draw() {
        guard counts, !resumed, let t = lock.withLock({ () -> Cx.Transfer? in
            guard hasLine || moving.map({ $0.timeIntervalSinceNow < -0.8 }) == true else { return nil }
            hasLine = true
            return transfer
        }) else { return }
        var parts: [String?] = [t.name, t.state == .paused ? "paused" : t.fraction.map { "\(Int($0 * 100))%" }, TransferWords.sizes(t.moved, of: t.bytes)]
        if t.state == .running {
            parts.append(t.speed.map { TransferWords.size(Int64($0)) + "/s" })
            parts.append(t.secondsLeft.map { TransferWords.left($0) + " left" })
        }
        CxSocket.complain(Data(("\r" + parts.compactMap { $0 }.joined(separator: "  ") + "\u{1b}[K").utf8))
    }
    private func endLine() { if lock.withLock({ defer { hasLine = false }; return hasLine }) { CxSocket.complain(Data("\n".utf8)) } }

    // MARK: What the user wants

    fileprivate func order(_ o: Cx.TransferOrder) {
        switch o {
        case .pause: control.want(.pause)
        case .resume: control.want(.run)
        case .stop: control.want(.stop)
        case .remove: break
        }
    }
    private func wished(_ w: Control.Wish) {
        switch w {
        case .pause:
            change { $0.state = .paused; $0.reason = nil }
            // Held at the other end, before this one knew of it.
            startTelling()
        case .run: change { $0.state = .running; $0.reason = nil }
        case .stop: break
        }
    }

    /// Ctrl-C and being told to end are a stop: what is unfinished goes too.
    private var caught: Int32 = 0
    private var signals: [any DispatchSourceSignal] = []
    private func catchSignals() {
        for s in [SIGINT, SIGTERM] {
            signal(s, SIG_IGN)
            let d = DispatchSource.makeSignalSource(signal: s, queue: .global())
            d.setEventHandler { [self] in
                lock.withLock { caught = s }
                control.want(.stop)
                DispatchQueue.global().asyncAfter(deadline: .now() + 15) { _exit(128 + s) }
            }
            d.resume()
            signals.append(d)
        }
    }

    // MARK: The work

    /// A machine that falls asleep closes nothing, and what is between here and
    /// there may hide that it is gone. So when nothing comes through for a while
    /// it is asked, by a connection of its own, whether it is there.
    private func watch() {
        let hosts = Set((sources.map(\.host) + [target.host]).compactMap { $0 })
        guard !hosts.isEmpty else { return }
        let after = Double(ProcessInfo.processInfo.environment["CX_STALL"] ?? "") ?? 15
        Thread.detachNewThread { [control] in
            while true {
                usleep(1_000_000)
                guard let s = control.stalled, s > after else { continue }
                let gone = hosts.first { h in
                    guard let fd = try? CxRemote.connect(h, unattended: true) else { return true }
                    defer { close(fd) }
                    return (try? CxSocket.call(fd, .init(op: .ping), timeoutMS: 10_000)) == nil
                }
                // It may have gone on while the machine was asked.
                guard let now = control.stalled, now > after else { continue }
                if let gone { control.cut("\(CxRemote.display(gone)) no longer answers") }
                // There, but not by this connection.
                else if now > after * 12 { control.cut("the connection was lost") }
                else { usleep(UInt32(after * 500_000)) }
            }
        }
    }

    /// Where each went, in order.
    func run() throws -> [String] {
        catchSignals()
        watch()
        if resumed { startTelling() }
        while true {
            do {
                if resumed || control.now != .run { control.waitToRun(); try control.check() }
                try copyAll()
                end(.done)
                return lock.withLock { job.landed }
            } catch {
                // Ctrl-C reaches the `ssh` that carries it too, whose end may be
                // seen before the signal is.
                if error is Lost, control.now == .run { usleep(300_000) }
                switch control.now {
                case .stop:
                    clean()
                    end(.stopped)
                    endLine()
                    let s = lock.withLock { caught }
                    if s != 0 { signal(s, SIG_DFL); cx_unblock_signals(); kill(getpid(), s); sleep(1) }
                    throw CxSocket.Failure("stopped")
                case .pause: continue
                case .run: break
                }
                guard hasBegun, error is Lost else {
                    clean()
                    end(.failed, "\(error)")
                    endLine()
                    throw error
                }
                if control.takeHeld() { continue }
                try wasLost(error)
            }
        }
    }
    private func wasLost(_ why: any Error) throws {
        control.want(.pause)
        change { $0.reason = Self.sentence("\(why)") }
        startTelling()
        if patient { return }
        // The server keeps it from here on. Without one that knows of it nobody
        // would ever ask for what is there.
        let home = telling.withLock { tellers.first { $0.end == .home } }
        home?.waitToAttach(2)
        endLine()
        guard let home, home.isAttached else { clean(); throw CxSocket.Failure("the connection was lost; nothing was changed") }
        // It must have heard the reason before this ends.
        usleep(400_000)
        throw CxSocket.Failure("\(why); what has arrived is kept. To go on: cx transfers resume \(transfer.id.prefix(8).lowercased())")
    }
    private static func sentence(_ s: String) -> String { s.prefix(1).uppercased() + s.dropFirst() }

    private func end(_ s: Cx.Transfer.State, _ why: String? = nil) {
        change {
            $0.state = s
            $0.reason = why.map(Self.sentence)
            if s == .done { $0.moved = $0.bytes ?? $0.moved }
        }
        if s == .done { endLine() }
        // The other machine may not answer any more; it finds out by itself.
        let limit = Date(timeIntervalSinceNow: 5), arrives = s == .done && !target.isAside
        // With nothing in it, no bytes have gone.
        if arrives { startTelling(arrival: true) }
        // What came to nothing is news at both ends, if it was at one.
        let isKnown = telling.withLock { !tellers.isEmpty }
        if isKnown, s != .done { startTelling() }
        for t in telling.withLock({ tellers }) {
            t.finish(by: limit, atAll: s == .done ? arrives && (t.end == .to || target.host == nil) : t.end == .home)
        }
    }
    /// Takes away what isn't whole. Not for long: nobody may be there. Under
    /// another name, as one that is started again uses the same.
    private func clean() {
        guard let folder else { return }
        let host = target.host, done = DispatchSemaphore(value: 0), line = """
        cd \(quote(folder)) && g=\(part)-$$ && mv \(part) $g 2>/dev/null || exit 0
        chmod -R u+w $g 2>/dev/null; rm -rf $g

        """
        Thread.detachNewThread {
            if let f = try? Far(host, line) { _ = f.stream.send(Data()); while let (kind, _) = f.stream.next(), kind != .json {} }
            done.signal()
        }
        _ = done.wait(timeout: .now() + 4)
    }

    /// Opens a stream; past the beginning, one that can't be is one that was lost.
    private func open(_ host: String?, _ line: String) throws -> CxStream {
        try control.check()
        do { return try Far(host, line).stream } catch { if hasBegun { throw Lost(description: "\(error)") }; throw error }
    }
    /// Runs a line to its end with nothing to read, and gives its output.
    private func output(_ host: String?, _ line: String, most: Int = Far.most) throws -> String {
        let s = try open(host, line + "\n")
        return try control.with([s]) {
            _ = s.send(Data())
            var all = Data()
            while let (kind, d) = s.next() {
                if kind == .json { try Far.check(JSONDecoder().decode(Cx.Reply.self, from: d)); return String(decoding: all, as: UTF8.self) }
                all += d
                guard all.count <= most else { throw CxSocket.Failure("the other machine answers with too much") }
            }
            throw Lost()
        }
    }

    // MARK: Looking

    private struct Node { var path: String, mode: UInt32, size: Int64, date: Int64, touched: Int64
        var isFile: Bool { mode & 0xF000 == 0x8000 }
        var isFolder: Bool { mode & 0xF000 == 0x4000 }
    }
    private struct Source {
        var isFolder = false, isProgram = false, size: Int64 = 0
        /// How many there are in a folder.
        var count: Int64 = 0
        /// Size, date and number of a file: whether it is still the same.
        var stamp = ""
        /// What is in a folder; nil when its names or its `tar` are such that it
        /// can only go as a whole.
        var nodes: [Node]?
    }
    /// GNU's `stat` and the one of macOS, told apart by what they take.
    private static let list = """
    if stat -c %s . >/dev/null 2>&1; then find . -exec stat -c '%f %s %Y %Z %n' {} +; else find . -exec stat -f '%Xp %z %m %c %N' {} +; fi
    """

    private func look(at i: Int) throws -> Source {
        let s = sources[i]
        let said = try output(s.host, """
        s=\(s.quoted)
        [ -e "$s" ] || { echo "$s: no such file" >&2; exit 1; }
        if [ -d "$s" ]; then
          \(job.recursive ? "" : "echo \"$s is a folder; use -r\" >&2; exit 1")
          cd "$s" || exit 1
          if [ -z "$(find . -name '*\\\\*' -o -name '*
        *' | head -n 1)" ] && printf '.\\0' | tar cf /dev/null --null --no-recursion -T - 2>/dev/null; then echo d; else echo D; fi
          \(Self.list)
        else
          [ -r "$s" ] || { echo "$s: not readable" >&2; exit 1; }
          if [ -x "$s" ]; then echo x; else echo f; fi
          stat -L -c '%s %Y %i' "$s" 2>/dev/null || stat -L -f '%z %m %i' "$s"
        fi
        """, most: job.recursive ? Far.most : 1 << 16)
        let lines = said.split(separator: "\n")
        guard let kind = lines.first, lines.count > 1 else { throw CxSocket.Failure("\(job.names[i]) can't be read") }
        // What it says decides where things are written, so none of it is
        // taken on trust.
        if kind == "f" || kind == "x" {
            let size = lines[1].split(separator: " ").first.flatMap { Int64($0) } ?? 0
            return Source(isProgram: kind == "x", size: try Self.sum([size]), stamp: String(lines[1]))
        }
        guard kind == "d" || kind == "D", job.recursive else { throw CxSocket.Failure("\(job.names[i]) can't be read") }
        let nodes = Self.nodes(lines.dropFirst())
        guard kind == "D" || nodes.allSatisfy({ Cx.Transfer.isInside($0.path) }) else { throw CxSocket.Failure("\(job.names[i]) lists files that are not in it") }
        return Source(isFolder: true, size: try Self.sum(nodes.filter(\.isFile).map(\.size)), count: Int64(nodes.count), nodes: kind == "d" ? nodes : nil)
    }
    private static func sum(_ sizes: [Int64]) throws -> Int64 {
        var all: Int64 = 0
        for n in sizes {
            guard n >= 0, n <= Cx.Transfer.most, all <= Cx.Transfer.most else { throw CxSocket.Failure("the sizes it gives can't be right") }
            all += n
        }
        return all
    }
    private static func nodes(_ lines: some Sequence<Substring>) -> [Node] {
        lines.compactMap { l in
            let p = l.split(separator: " ", maxSplits: 4, omittingEmptySubsequences: false)
            guard p.count == 5, let mode = UInt32(p[0], radix: 16), let size = Int64(p[1]), let date = Int64(p[2]), let touched = Int64(p[3]) else { return nil }
            return Node(path: String(p[4]), mode: mode, size: size, date: date, touched: touched)
        }
    }

    // MARK: Copying

    private func copyAll() throws {
        // All of them first: a name that is wrong is known before any is copied.
        var found: [Source] = []
        for i in sources.indices { found.append(try look(at: i)) }
        let all = try Self.sum(found.map(\.size))
        if let most, all > most { throw CxSocket.Failure("more than \(TransferWords.size(most))") }
        change { t in
            t.bytes = all
            t.isFolder = found.count == 1 && found[0].isFolder ? true : nil
        }
        for i in sources.indices.dropFirst(job.landed.count) {
            let before = found[..<i].reduce(0) { $0 + $1.size }
            let path = try found[i].isFolder ? copyFolder(i, found[i], before) : copyFile(i, found[i], before)
            lock.withLock { job.landed.append(path); job.stamp = nil }
        }
    }

    /// Finds the folder it goes in, and its name there.
    private func place(_ i: Int, isFolder: Bool) throws -> (name: String, there: Int64) {
        let said = try output(target.host, """
        d=\(target.quoted); n=\(quote(job.names[i])); p=\(part)
        \(target.path.hasSuffix("/") || sources.count > 1 ? "mkdir -p \"$d\" || exit 1" : isFolder ? "mkdir -p \"$(dirname \"$d\")\" || exit 1" : "")
        if [ -d "$d" ]; then cd "$d" || exit 1; else n=$(basename "$d"); cd "$(dirname "$d")" || exit 1; fi
        \(isFolder ? "[ ! -e \"./$n\" ] || [ -d \"./$n\" ] || { echo \"$PWD/$n is no folder\" >&2; exit 1; }"
            : job.keeps == true ? "" : "[ ! -d \"./$n\" ] || { echo \"$PWD/$n is a folder\" >&2; exit 1; }")
        s=0; [ ! -f "$p" ] || s=$(wc -c < "$p")
        printf '%s\\0%s\\0%s\\0' "$PWD" "$n" "$((s))"
        """).split(separator: "\0", omittingEmptySubsequences: false)
        guard said.count > 2 else { throw CxSocket.Failure("its place can't be found") }
        lock.withLock { job.folder = String(said[0]) }
        return (String(said[1]), Int64(said[2]) ?? 0)
    }
    private var inFolder: String { "cd \(quote(folder ?? ".")) || exit 1\n" }
    private func landed(_ name: String) -> String { (folder == "/" ? "" : folder ?? "") + "/" + name }

    private func copyFile(_ i: Int, _ s: Source, _ before: Int64) throws -> String {
        let (name, there) = try place(i, isFolder: false)
        let size = try send(from: sources[i], sources[i].quoted, to: quote(part), stamp: s.stamp, size: s.size, there: there, before)
        _ = try output(target.host, inFolder + """
        [ "$(wc -c < \(part))" -eq \(size) ] || { echo "not all of it has arrived" >&2; exit 1; }
        \(s.isProgram ? "chmod +x \(part) || exit 1" : "")
        \(job.keeps == true ? "" : "mv -f \(part) \(quote("./" + name)); exit")
        """)
        return landed(job.keeps == true ? try settle(name) : name)
    }
    /// Gives the part the first free name of its own. A link fails where a file
    /// is, also one that came this moment; not every disk has links.
    private func settle(_ name: String) throws -> String {
        let stem = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        let said = try output(target.host, inFolder + """
        i=1; n=\(quote("./" + name))
        while :; do
          if [ ! -e "$n" ] && [ ! -L "$n" ]; then
            if ln \(part) "$n" 2>/dev/null; then rm -f \(part); break; fi
            if [ ! -e "$n" ] && [ ! -L "$n" ]; then mv -n \(part) "$n" || exit 1; [ -e \(part) ] || break; fi
          fi
          i=$((i+1)); [ $i -lt 1000 ] || { echo "no name is free" >&2; exit 1; }
          n=\(quote("./" + stem))" $i"\(ext.isEmpty ? "" : quote("." + ext))
        done
        printf %s "$n"
        """)
        return String(said.dropFirst(2))
    }

    /// Writes one file's content to `path` in the folder there, from where that
    /// ends, if it is of the same file. Gives its size.
    private func send(from: Place, _ source: String, to path: String, stamp: String, size: Int64, there: Int64, _ before: Int64) throws -> Int64 {
        let same = lock.withLock { job.stamp == stamp }
        // Whole blocks: `dd` finds its place by these. Written at their place
        // and not at the end, they are right even if the one that was cut off
        // is still writing its last.
        let blocks = same ? there / Self.block : 0, start = blocks * Self.block
        if start == 0 {
            // Known to be empty before it counts as being of this file.
            _ = try self.output(target.host, inFolder + ": > \(path)")
            lock.withLock { job.stamp = stamp }
        }
        let input = try open(from.host, start == 0 ? "exec cat -- \(source)\n" : "exec tail -c +\(start + 1) -- \(source)\n")
        var output: CxStream?
        do {
            output = try open(target.host, inFolder + """
            e=$(dd of=\(path) bs=\(Self.block) seek=\(blocks) conv=notrunc 2>&1) || { echo "$e" | grep -v records >&2; exit 1; }

            """)
        } catch { close(input.fd); throw error }
        moved(to: before + start)
        return try start + pump(input, output!, most: Self.leeway + 2 * max(0, size - start), held: false) { self.moved(to: before + start + $0) }
    }

    private func copyFolder(_ i: Int, _ s: Source, _ before: Int64) throws -> String {
        let (name, _) = try place(i, isFolder: true)
        let from = "cd \(sources[i].quoted) || exit 1\n"
        // From a time before, if it is there at all.
        let had = hasBegun ? Self.nodes(try output(target.host, inFolder + "[ -d \(part) ] || exit 0; cd \(part) && { \(Self.list); }").split(separator: "\n")) : []
        var there = Dictionary(had.map { ($0.path, $0) }) { a, _ in a }
        if let nodes = s.nodes {
            let large = nodes.filter { $0.isFile && $0.size >= Self.large }, isLarge = Set(large.map(\.path))
            // `tar` that is cut off gives the file it was at its full size and
            // date all the same, so the last ones it wrote don't count.
            let last = had.filter { $0.isFile && !isLarge.contains($0.path) }.map(\.touched).max() ?? 0
            there = there.filter { isLarge.contains($0.key) || $0.value.touched < last - 1 }
            func isThere(_ n: Node) -> Bool { there[n.path].map { $0.isFile && $0.size == n.size && $0.date == n.date } ?? false }
            var done = before + nodes.filter { $0.isFile && isThere($0) }.reduce(0) { $0 + $1.size }

            for n in large where !isThere(n) {
                let to = part + "/" + n.path.dropFirst(2), dir = (to as NSString).deletingLastPathComponent
                // What `tar` left from before a pause may hold links, and
                // through one this would be written anywhere.
                let steps = to.split(separator: "/").indices.map { i in to.split(separator: "/")[...i].joined(separator: "/") }
                _ = try self.output(target.host, inFolder + """
                for p in \(steps.map(quote).joined(separator: " ")); do [ ! -L "$p" ] || { echo "$p is a link" >&2; exit 1; }; done
                mkdir -p \(quote(dir))
                """)
                let sent = try send(from: sources[i], "\(sources[i].quoted)/\(quote(String(n.path.dropFirst(2))))", to: quote(to), stamp: "\(n.size) \(n.date) \(n.path)", size: n.size, there: there[n.path]?.size ?? 0, done)
                _ = try self.output(target.host, inFolder + "chmod \(String(n.mode & 0o777, radix: 8)) \(quote(to)) && TZ=UTC0 touch -t \(Self.stamp(n.date)) \(quote(to))")
                guard sent >= n.size else { throw CxSocket.Failure("\(n.path.dropFirst(2)) got shorter while it was copied") }
                done += n.size
            }

            let rest = nodes.filter { !isLarge.contains($0.path) && !($0.isFile && isThere($0)) }
            try stream(from + "exec tar cf - --null --no-recursion -T -\n", sources[i].host, list: Data(rest.map { $0.path + "\0" }.joined().utf8),
                       weight: rest.reduce(0) { $0 + 512 + ($1.isFile ? ($1.size + 511) / 512 * 512 : 0) }, bytes: rest.filter(\.isFile).reduce(0) { $0 + $1.size }, done)
            // What a copy that was stopped still takes away may have been these.
            for from in stride(from: 0, to: large.count, by: 200) {
                let all = large[from..<min(from + 200, large.count)].map { "\(quote(part + "/" + $0.path.dropFirst(2)))" }
                _ = try self.output(target.host, inFolder + "for p in \(all.joined(separator: " ")); do [ -f \"$p\" ] || { echo \"not all of it has arrived\" >&2; exit 1; }; done")
            }
        } else {
            if !had.isEmpty { _ = try output(target.host, inFolder + "chmod -R u+w \(part); rm -rf \(part)") }
            try stream(from + "exec tar cf - .\n", sources[i].host, list: nil, weight: s.size + s.count * 512, bytes: s.size, before)
        }
        // Into one that is there already, as `tar` puts it.
        let to = quote("./" + name)
        _ = try output(target.host, inFolder + """
        if [ -d \(to) ]; then
          (cd \(part) && tar cf - .) | (cd \(to) && tar xf -) || exit 1
          chmod -R u+w \(part); rm -rf \(part)
        else mv \(part) \(to); fi
        """)
        return landed(name)
    }
    private func stream(_ line: String, _ host: String?, list: Data?, weight: Int64, bytes: Int64, _ before: Int64) throws {
        let input = try open(host, line)
        let output: CxStream
        do { output = try open(target.host, inFolder + "mkdir -p \(part) && cd \(part) && exec tar xf -\n") } catch { close(input.fd); throw error }
        // How much of the files is in what has gone by can only be told about.
        let share = weight > 0 ? min(1, Double(bytes) / Double(weight)) : 0
        _ = try pump(input, output, list: list, most: Self.leeway + 8 * weight, held: true) { self.moved(to: before + min(bytes, Int64(Double($0) * share))) }
    }
    private static func stamp(_ t: Int64) -> String {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        let d = c.dateComponents([.year, .month, .day, .hour, .minute, .second], from: Date(timeIntervalSince1970: Double(t)))
        return String(format: "%04d%02d%02d%02d%02d.%02d", d.year!, d.month!, d.day!, d.hour!, d.minute!, d.second!)
    }

    private final class Answer: @unchecked Sendable {
        let lock = NSLock(), done = DispatchSemaphore(value: 0)
        private var isIn = false, reply: Cx.Reply?
        func set(_ r: Cx.Reply?) { lock.withLock { isIn = true; reply = r }; done.signal() }
        var isEarly: Bool { lock.withLock { isIn } }
        var value: Cx.Reply? { lock.withLock { reply } }
        var isGood: Bool { value.map { $0.ok && $0.exitCode ?? 0 == 0 } ?? false }
        func wait(_ s: Double) { if done.wait(timeout: .now() + s) == .success { done.signal() } }
    }
    /// A file may grow while it is copied, and `tar` adds to a name what it
    /// needs. Beyond that somebody is only filling the disk.
    private static let leeway: Int64 = 256 << 20
    /// What the one puts out into the other, both to their ends.
    private func pump(_ input: CxStream, _ output: CxStream, list: Data? = nil, most: Int64, held: Bool, _ each: @escaping (Int64) -> Void) throws -> Int64 {
        try control.with([input, output], held: held) {
            // Beside the reading: it takes the list as it goes.
            let listed = DispatchSemaphore(value: 0)
            Thread.detachNewThread {
                var rest = list ?? Data()
                while !rest.isEmpty, input.send(rest.prefix(1 << 16)) { rest = Data(rest.dropFirst(1 << 16)) }
                _ = input.send(Data())
                listed.signal()
            }
            let answer = Answer()
            Thread.detachNewThread {
                var r: Cx.Reply?
                while let (kind, d) = output.next() { if kind == .json { r = try? JSONDecoder().decode(Cx.Reply.self, from: d); break } }
                answer.set(r)
            }
            defer {
                // Out of both before they are closed.
                shutdown(input.fd, Int32(SHUT_RDWR)); shutdown(output.fd, Int32(SHUT_RDWR))
                listed.wait(); answer.done.wait()
            }
            var n: Int64 = 0, end: Cx.Reply?, isWhole = false
            while let (kind, d) = input.next() {
                if kind == .json { end = try? JSONDecoder().decode(Cx.Reply.self, from: d); break }
                if d.isEmpty { isWhole = true; continue }
                try control.pass()
                // `tar` ends at the end of what it takes for the archive, and
                // leaves the padding after it.
                if !answer.isEarly, !output.send(d) { answer.wait(0.5) }
                if answer.isEarly, !answer.isGood { break }
                hasBegun = true
                n += Int64(d.count)
                guard n <= most else { throw CxSocket.Failure("far more arrives than there was to copy") }
                each(n)
            }
            // The one that writes ended first: it says why, or its machine is gone.
            if answer.isEarly, !answer.isGood { try Far.check(answer.value); throw Lost() }
            try Far.check(end)
            guard isWhole else { throw Lost() }
            guard output.send(Data()) || answer.isEarly else { throw Lost() }
            // Handed back to the `defer`, which waits for it as well.
            answer.done.wait(); answer.done.signal()
            try Far.check(answer.value)
            return n
        }
    }
}

// MARK: The commands

func copy(_ a: Arguments) throws {
    if let id = a.values["--continue"]?.last { try goOn(id) }
    guard a.words.count > 1 else { fail("usage: cx cp [-r] FROM... TO, either as machine:path", 64) }
    // A path here is taken from where this runs, which is not where the server is.
    func whole(_ p: Place) -> String {
        if let h = p.host { return h + ":" + p.path }
        guard !p.path.hasPrefix("/"), !p.path.hasPrefix("~") else { return p.path }
        let path = URL(fileURLWithPath: p.path, relativeTo: URL(fileURLWithPath: FileManager.default.currentDirectoryPath)).standardizedFileURL.path
        return p.path.hasSuffix("/") && !path.hasSuffix("/") ? path + "/" : path
    }
    let from = a.words.dropLast().map { Place($0) }
    var job = Cx.Transfer.Job(from: from.map(whole), names: from.map(\.name), to: whole(Place(a.words.last!)), recursive: a.flags.contains("-r"))
    if a.flags.contains("--keep") {
        guard !job.recursive else { fail("--keep is for files, not with -r", 64) }
        job.keeps = true
    }
    let landed = try Copier(job, patient: a.flags.contains("--wait"), hidden: a.flags.contains("--hidden"), most: a.values["--most"]?.last.flatMap(Int64.init)).run()
    if json { try printJSON(landed) } else { for l in landed { print(l) } }
}

/// Started by the server for a transfer whose own `cx` is gone. It waits for
/// the user, and ends when the server closes its connection.
private func goOn(_ id: String) throws -> Never {
    var r = Cx.Request(op: .transfers, id: id)
    r.text = "job"
    guard let t = try ask(r).transfers?.first, let job = t.job else { fail("no such transfer") }
    Thread.detachNewThread {
        var b: UInt8 = 0
        while read(STDIN_FILENO, &b, 1) > 0 {}
        _exit(0)
    }
    _ = try? Copier(job, resuming: t, patient: true, hidden: false).run()
    exit(0)
}

func transfersCommand(_ a: Arguments) throws {
    func get(_ what: String? = nil, _ id: String? = nil) throws -> [Cx.Transfer] {
        var r = Cx.Request(op: .transfers, id: id)
        r.text = what
        let reply = try request(r)
        if !reply.ok { fail(reply.error == "unreadable request" ? "the server is older than this cx, or the Conterm X there is" : reply.error ?? "refused") }
        return reply.transfers ?? []
    }
    let all = try get()
    guard let word = a.words.first else {
        if json { return try printJSON(all) }
        for t in all { print(line(t)) }
        return
    }
    if word == "clear" { _ = try get("remove"); return try finished() }
    guard ["pause", "resume", "stop", "remove"].contains(word) else { fail("usage: cx transfers [pause | resume | stop | remove [ID]] [clear]", 64) }
    let fits = all.filter { word == "remove" ? !$0.isActive : word == "resume" ? $0.state == .paused || $0.canRestart == true : $0.isActive }
    let id: String
    if a.words.count > 1 { id = pick(a.words[1], from: all.map(\.id), "transfer") }
    else if fits.count == 1 { id = fits[0].id }
    else { fail(fits.isEmpty ? "there is nothing to \(word)" : "\(fits.count) could be meant; name one", fits.isEmpty ? 2 : 3) }
    _ = try get(word, id)
    try finished()
}
private func line(_ t: Cx.Transfer) -> String {
    let how = t.state == .running ? [t.speed.map { TransferWords.size(Int64($0)) + "/s" }, t.secondsLeft.map { TransferWords.left($0) + " left" }] : [t.reason]
    return ([t.id.prefix(8).lowercased(), t.state.rawValue, t.state == .done ? nil : t.fraction.map { "\(Int($0 * 100))%" },
             t.state == .done ? t.bytes.map(TransferWords.size) : TransferWords.sizes(t.moved, of: t.bytes), t.name, TransferWords.place(t)] + how)
        .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  ")
}
