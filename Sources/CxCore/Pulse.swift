import CxSys
import Foundation

/// Whether the other end of a connection to another machine is still there,
/// judged by what comes from it.
///
/// One that is out of reach looks like one that has nothing to say. TCP notices
/// only once something is sent, in its own time, and not at all behind a node
/// or an `ssh` that is still here; whoever only listens would wait for ever. So
/// after a while of silence the other end is asked for a word: sooner when
/// something was typed, and at once when this machine has slept.
public struct Pulse: Sendable {
    public enum Finding: Equatable, Sendable {
        case fine
        /// Send it `question`.
        case ask
        /// It should have answered by now. It may only be slow.
        case quiet
        /// It is time for a new connection.
        case gone
    }
    /// Any server answers it, on any connection.
    public static let question = (try? Cx.frame(json: Cx.Request(op: .ping))) ?? Data()

    /// Seconds of silence before it is asked, and after something was typed.
    static let calm = 15.0, eager = 1.0
    /// Seconds it has to answer: until that is worth a word, and until it is
    /// given up on. After sleep a connection is more often gone than slow.
    static let patience = (quiet: 2.5, gone: 10.0), afterSleep = (quiet: 1.0, gone: 3.0)

    /// Seconds on a clock that goes on while the machine sleeps.
    public static var now: Double {
        var t = timespec()
        #if os(Linux)
        clock_gettime(CLOCK_BOOTTIME, &t)
        #else
        clock_gettime(CLOCK_MONOTONIC, &t)
        #endif
        return Double(t.tv_sec) + Double(t.tv_nsec) / 1e9
    }

    private var heard, looked: Double
    private var typed, asked: Double?
    private var hasSlept = false
    public private(set) var isQuiet = false

    public init(at now: Double = now) { (heard, looked) = (now, now) }

    /// Anything came. Whether it had been quiet for too long.
    @discardableResult
    public mutating func hear(at now: Double = now) -> Bool {
        defer { (heard, typed, asked, isQuiet) = (now, nil, nil, false) }
        return isQuiet
    }

    /// Something was sent that most often gets an answer.
    public mutating func type(at now: Double = now) { if typed == nil { typed = now } }

    /// To be called after everything that came, and at every `Beat`.
    public mutating func look(at now: Double = now) -> Finding {
        defer { looked = now }
        if Beat.hasSlept(since: looked, now) {
            (asked, hasSlept) = (now, true)
            return .ask
        }
        guard let asked else {
            guard now - heard >= Self.calm || typed.map({ now - $0 >= Self.eager }) ?? false else { return .fine }
            (self.asked, hasSlept) = (now, false)
            return .ask
        }
        let patience = hasSlept ? Self.afterSleep : Self.patience
        if now - asked >= patience.gone { return .gone }
        if !isQuiet, now - asked >= patience.quiet {
            isQuiet = true
            return .quiet
        }
        return .fine
    }

    /// How long nothing can be found that a `Beat` would be too late for, in
    /// milliseconds as `poll` takes them: -1 for as long as it likes.
    public func rest(at now: Double = now) -> Int32 {
        let patience = hasSlept ? Self.afterSleep : Self.patience
        let due = asked.map { $0 + (isQuiet ? patience.gone : patience.quiet) } ?? typed.map { $0 + Self.eager }
        return due.map { Int32(max(0, $0 - now) * 1000) + 1 } ?? -1
    }

    /// Reads as `read` does, from a connection that nothing else is waited for
    /// on. It is also at its end when nobody is there any more. `typed` is asked
    /// after each `nudge`.
    public mutating func receive(from fd: Int32, _ beat: Beat, _ nudge: Nudge? = nil, into buffer: inout [UInt8], typed: () -> Bool = { false },
                                 ask: () -> Void, quiet: (Bool) -> Void) -> Int {
        while true {
            if typed() { type() }
            var fds = [pollfd(fd: fd, events: Int16(POLLIN), revents: 0), pollfd(fd: beat.fd, events: Int16(POLLIN), revents: 0),
                       pollfd(fd: nudge?.fd ?? -1, events: Int16(POLLIN), revents: 0)]
            if poll(&fds, 3, rest()) < 0, errno != EINTR { return -1 }
            if fds[1].revents != 0 { beat.took() }
            if fds[2].revents != 0 { nudge?.took() }
            if fds[0].revents != 0 {
                let n = read(fd, &buffer, buffer.count)
                if n < 0, errno == EINTR { continue }
                if n > 0 {
                    if hear() { quiet(false) }
                    // What had come before it slept says nothing of now.
                    if look() == .ask { ask() }
                }
                return n
            }
            switch look() {
            case .fine: break
            case .ask: ask()
            case .quiet: quiet(true)
            case .gone:
                CxSocket.giveUp(fd)
                return 0
            }
        }
    }
}

/// Ends another thread's wait.
public final class Nudge: Sendable {
    let fd: Int32
    private let end: Int32
    public init() {
        var ends: [Int32] = [-1, -1]
        if pipe(&ends) == 0 { for e in ends { _ = fcntl(e, F_SETFL, O_NONBLOCK); _ = fcntl(e, F_SETFD, FD_CLOEXEC) } }
        (fd, end) = (ends[0], ends[1])
    }
    deinit { for e in [fd, end] where e >= 0 { close(e) } }
    /// When it is full, enough is on its way already.
    public func give() { var b: UInt8 = 0; _ = write(end, &b, 1) }
    func took() { var b = [UInt8](repeating: 0, count: 256); while read(fd, &b, b.count) > 0 {} }
}

/// Hears that a machine was reached, by whichever program of this user. Those that
/// wait for it each try in their own time; so they come back together. Only on a
/// Mac: elsewhere `fd` is -1, which `poll` skips.
public final class Reached: Sendable {
    public let fd: Int32
    private let token: Int32
    public init(_ host: String) {
        var token: Int32 = -1
        fd = cx_hear(Self.word(host), &token)
        self.token = token
    }
    deinit { if fd >= 0 { cx_hear_end(token) } }
    public func took() { var b = [UInt8](repeating: 0, count: 256); while read(fd, &b, b.count) > 0 {} }

    public static func tell(_ host: String) { cx_tell(word(host)) }
    /// Under a prefix that is this user's alone to tell. Everyone can look for
    /// names, so the host's isn't in it.
    private static func word(_ host: String) -> String {
        let sum = host.utf8.reduce(0xcbf2_9ce4_8422_2325 as UInt64) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
        return "user.uid.\(getuid()).conterm-x.reached.\(String(sum, radix: 36))"
    }
}

/// Whether the window of a pane is out of sight, from the app to the `cx attach`
/// that runs in it. It stays true until it is told otherwise, also for one that
/// starts later. Only on a Mac, as `Reached`.
public final class Rest: Sendable {
    /// The variable with the name, which nobody else has.
    public static let variable = "CONTERM_REST"
    public let name: String, fd: Int32
    private let token: Int32, word: String
    public init(_ name: String) {
        self.name = name
        word = "user.uid.\(getuid()).conterm-x.rest.\(name)"
        var token: Int32 = -1
        fd = cx_hear(word, &token)
        self.token = token
    }
    deinit { if fd >= 0 { cx_hear_end(token) } }
    public var isOut: Bool { fd >= 0 && cx_noted(token) == 1 }
    public func tell(_ isOut: Bool) {
        guard fd >= 0 else { return }
        cx_note(token, isOut ? 1 : 0)
        cx_tell(word)
    }
    public func took() { var b = [UInt8](repeating: 0, count: 256); while read(fd, &b, b.count) > 0 {} }
}

/// What to look at things by every few seconds. The time asleep counts, so
/// there is one as the machine wakes.
public final class Beat: @unchecked Sendable {
    static let every = 5.0
    /// Can be read from at each. -1, which `poll` skips, when there is none.
    public let fd: Int32
    public init() { fd = cx_beat(Int32(Self.every)) }
    deinit { if fd >= 0 { close(fd) } }
    public func took() { cx_beat_took(fd) }

    /// Nobody looked for so long that the machine slept. One that was only held
    /// up isn't harmed by being taken for it.
    public static func hasSlept(since looked: Double, _ now: Double = Pulse.now) -> Bool { now - looked > 2 * Self.every + 2 }

    /// Waits, but no longer than until the machine has slept: what was out of
    /// reach before may not be now. Nor after a `nudge`.
    public func wait(_ seconds: Double, or nudge: Nudge? = nil) {
        let end = Pulse.now + seconds
        var looked = Pulse.now
        while true {
            let now = Pulse.now
            guard now < end, !Self.hasSlept(since: looked, now) else { return }
            looked = now
            var p = [pollfd(fd: fd, events: Int16(POLLIN), revents: 0), pollfd(fd: nudge?.fd ?? -1, events: Int16(POLLIN), revents: 0)]
            _ = poll(&p, 2, Int32(min(end - now, Self.every + 1) * 1000) + 1)
            if p[0].revents != 0 { took() }
            if p[1].revents != 0 { nudge?.took(); return }
        }
    }
}
