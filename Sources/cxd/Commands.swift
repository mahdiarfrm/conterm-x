import CxCore
import Foundation

/// The commands that a pane's shell says it ran, each with its output.
///
/// The output isn't kept a second time: of each command it is known where in the
/// pane's own screen it begins and ends, and it is read from there. So it has its
/// colours, it takes no memory, and what was cleared or has left the history is
/// gone here too.
///
/// Only what a shell marks counts. Nothing is recorded of a line that opens another
/// shell, as what follows is typed into that, of an agent, and of a program that had
/// the whole screen to itself and left nothing behind.
final class Commands {
    /// Each place on the screen is one more for the library to look after whenever
    /// the width changes. With these it takes some milliseconds, and with ten times
    /// as many a tenth of a second for each step of a window being resized.
    private static let most = 200
    /// Of a line, in characters. The shell's own report of it ends there as well.
    private static let longest = 2000

    private enum Place {
        case followed(Screen.Anchor)
        /// On the shell's screen, while another is in front of it and nothing there
        /// can be followed. Good for as long as no line is laid out anew.
        case known(Screen.Point, columns: UInt16)
    }
    private struct Entry {
        var ran: Cx.Ran
        var usedFullScreen = false
        /// Where its output begins. Once that has left the history it goes on from the
        /// first row there is.
        var from: Place?
        /// The first place that is no longer its output. The cell before it is the
        /// one followed when nothing comes after it in its row.
        var to: Place?, isToFull = false
        /// Its output still begins right below the line that was typed.
        var hasPrompt = true
        /// As at the last snapshot.
        var then: Places?
    }
    fileprivate struct Places: Codable, Equatable { var from: Screen.Point?, to: Screen.Point? }

    private let screen: Screen
    private var all: [Entry] = []
    /// The number of the last one begun, recorded or not.
    private var last: UInt64
    /// It has yet to end.
    private var isOpen = false
    /// No shell has said anything yet, so there is nothing to look after but that.
    private var isIdle = true
    private var breaks = ScreenBreaks()

    init(_ screen: Screen) {
        self.screen = screen
        last = 0
        then = Then(at: 0, last: 0, isOpen: false)
    }
    /// The pane was there before the machine went down, and had as many then.
    func goOn(after n: UInt64) { last = max(last, n) }

    // MARK: What is asked

    private func index(_ number: UInt64) -> Int? { all.lastIndex { $0.ran.number == number } }
    private var open: Int? { isOpen ? index(last) : nil }

    /// The oldest first. One that has the whole screen now may turn out to be none.
    var list: [Cx.Ran] {
        prune()
        return all.indices.lazy.filter { !(self.all[$0].usedFullScreen && $0 == self.open && self.screen.onAlternate) }.map { self.now(self.all[$0].ran) }
    }
    private func now(_ r: Cx.Ran) -> Cx.Ran {
        var r = r
        if r.running { r.seconds = max(0, Date().timeIntervalSince1970 - r.began) }
        return r
    }
    /// What the shell last reported, unless that isn't recorded.
    var latest: Cx.Ran? { index(last).map { now(all[$0].ran) } }
    /// The number of the last one that the shell reported.
    var count: UInt64 { last }

    /// What a command printed, as it reads on the screen. `isCut`: its beginning is
    /// no longer there.
    func output(of number: UInt64, lines: Int? = nil, colors: Bool = false) -> (text: String, isCut: Bool)? {
        guard let i = index(number) else { return nil }
        let from = point(all[i].from)
        // What is on the shell's screen behind a full-screen program is whole only
        // once that has left.
        guard var to = i == open ? (screen.onAlternate ? nil : screen.end) : point(all[i].to) else { return nil }
        if all[i].isToFull { to.x += 1 }
        return (screen.text(from: from ?? .init(x: 0, y: 0), to: to, lines: lines, colors: colors), from == nil)
    }

    private func point(_ p: Place?) -> Screen.Point? {
        switch p {
        case .followed(let a): a.point
        case .known(let p, let columns): columns == screen.columns ? p : nil
        case nil: nil
        }
    }

    // MARK: What the shell says

    func marked(_ m: Screen.Mark, typed: String?, folder: String?) {
        isIdle = false
        if case .prompt = m { isPrompted = true }
        switch m {
        case .prompt, .input:
            // A prompt before the command has ended is that of a shell inside it.
            if let i = open { all.remove(at: i) }
            isOpen = false
        case .output(let line):
            if isOpen { return name(line) }
            isOpen = true
            last += 1
            let here = screen.anchor(screen.cursor)
            if isCatchingUp {
                if let i = index(last) { all[i].from = here.map { .followed($0) } }
                return
            }
            guard let here else { return }
            prune()
            let line = line ?? typed ?? screen.typedLine()
            guard !(line.map(ShellLine.opensShell) ?? false) else { return }
            if all.count >= Self.most { all.removeFirst(all.count - Self.most + 1) }
            all.append(Entry(ran: .init(number: last, command: line.map(Self.short), folder: folder, began: Date().timeIntervalSince1970), from: .followed(here)))
        case .finished(let status):
            guard let i = open else { isOpen = false; return }
            isOpen = false
            var end = screen.endOfOutput
            if end.x >= screen.columns { end.x -= 1; all[i].isToFull = true }
            guard let to = screen.anchor(end) else { all.remove(at: i); return }
            all[i].to = .followed(to)
            if isCatchingUp { return }
            all[i].ran = now(all[i].ran)
            all[i].ran.running = false
            all[i].ran.status = status
            if all[i].usedFullScreen, output(of: last)?.text.allSatisfy(\.isWhitespace) ?? true { all.remove(at: i) }
        }
    }
    /// Some shells say which command it is only after they have said that one began.
    private func name(_ line: String?) {
        guard !isCatchingUp, let line, let i = open else { return }
        if ShellLine.opensShell(line) { all.remove(at: i) } else { all[i].ran.command = Self.short(line) }
    }
    private static func short(_ line: String) -> String { String(line.prefix(longest)) }

    /// What runs turned out to be no command: an agent, or a shell somewhere else.
    func forgetOpen() { if !isCatchingUp, let i = open { all.remove(at: i) } }

    // MARK: What is printed

    /// Hands output to `write` in pieces, so that it is known at each where a program
    /// clears the screen or prints over what was there before it.
    func pass(_ raw: UnsafeRawBufferPointer, to write: (UnsafeRawBufferPointer) -> Void) {
        var from = 0, at = 0
        while at < raw.count {
            let what: ScreenBreaks.Kind?
            (at, what) = breaks.next(in: raw, from: at)
            // Until a shell says something, all else can go on in one piece.
            if isIdle, what != .marked, at < raw.count { continue }
            if at > from { write(.init(rebasing: raw[from..<at])) }
            passed += at - from
            from = at
            if what == .marked {
                if isPrompted, !screen.onAlternate { marks.append((passed, Screen.promptMark(last + 1))) }
                isPrompted = false
            } else if let what { happened(what) }
        }
        if isOpen, !screen.onAlternate { takeRows(from: screen.cursor.y) }
    }

    /// What was passed on since the last time has these to be put in, each after so
    /// many bytes: where a prompt begins, and the number of what is typed there.
    func takeMarks() -> [(at: Int, mark: Data)] {
        defer { (marks, passed) = ([], 0) }
        return marks
    }
    private var marks: [(at: Int, mark: Data)] = [], passed = 0
    private var isPrompted = false

    /// The same for all prompts that are on the screen and in the history.
    var prompts: Screen.Prompts? {
        guard !isIdle else { return nil }
        var p = Screen.Prompts(next: isOpen ? nil : last + 1)
        for e in all where e.hasPrompt { if let from = point(e.from) { p.above[from.y] = e.ran.number } }
        return p
    }

    private func happened(_ what: ScreenBreaks.Kind) {
        if what == .switched {
            if !screen.onAlternate { follow() } else if let i = open { all[i].usedFullScreen = true }
            return
        }
        guard !screen.onAlternate else { return }
        switch what {
        case .cleared: takeRows(from: screen.top)
        case .placed: takeRows(from: screen.cursor.y)
        case .reset: all = open.map { i in [all[i]] } ?? []
        case .erased: prune()
        case .switched, .marked: break
        }
    }

    /// What was in a row and those below is gone, or about to be printed over: they
    /// belong to the command that runs. Above its own beginning it does this to
    /// those before it, and there its output begins from then on.
    private func takeRows(from row: UInt32) {
        if let i = open, let from = point(all[i].from), from.y > row {
            all[i].from = screen.anchor(.init(x: 0, y: row)).map { .followed($0) }
            all[i].hasPrompt = false
        }
        // They are in their order on the screen, so most often only one is looked at.
        for i in all.indices.reversed() where i != open {
            guard let to = point(all[i].to) else { continue }
            if to.y < row || to.y == row && to.x == 0 { break }
            all.remove(at: i)
        }
    }

    /// Lets go of those whose last row isn't there any more. Erased with the rest of
    /// the history, it is said to be at the very first place of the screen.
    private func prune() {
        guard !isCatchingUp else { return }
        all.removeAll { !$0.ran.running && point($0.to).map { $0 == .init(x: 0, y: 0) } ?? true }
    }

    // MARK: The next server

    /// As much as the next server has to know. Places are those at the snapshot it
    /// starts from: what was printed since tells it the rest again.
    struct Kept: Codable, Equatable {
        fileprivate struct Entry: Codable, Equatable { var ran: Cx.Ran, usedFullScreen: Bool, isToFull: Bool, hasPrompt: Bool, then: Places? }
        fileprivate var then: Then, last: UInt64, all: [Entry]
    }
    fileprivate struct Then: Codable, Equatable { var at: UInt64, last: UInt64, isOpen: Bool }
    private var then: Then

    var kept: Kept {
        Kept(then: then, last: last, all: all.map { .init(ran: $0.ran, usedFullScreen: $0.usedFullScreen, isToFull: $0.isToFull, hasPrompt: $0.hasPrompt, then: $0.then) })
    }
    func tookSnapshot(at: UInt64) {
        then = Then(at: at, last: last, isOpen: isOpen)
        for i in all.indices { all[i].then = Places(from: point(all[i].from), to: point(all[i].to)) }
    }

    /// Goes on with what the server before had, on the screen as it was after `at`.
    /// What was printed since is to follow, and then `caughtUp`.
    init(_ screen: Screen, _ kept: Kept?, from at: UInt64, isWhole: Bool) {
        self.screen = screen
        isCatchingUp = true
        guard let kept, isWhole, kept.then.at == at else {
            last = kept?.last ?? 0
            then = Then(at: at, last: last, isOpen: false)
            return
        }
        then = kept.then
        last = kept.then.last
        isOpen = kept.then.isOpen
        newest = kept.last
        isIdle = kept.last == 0
        func known(_ p: Screen.Point?) -> Place? { p.map { .known($0, columns: screen.columns) } }
        all = kept.all.map { Entry(ran: $0.ran, usedFullScreen: $0.usedFullScreen, from: known($0.then?.from), to: known($0.then?.to), isToFull: $0.isToFull, hasPrompt: $0.hasPrompt, then: $0.then) }
        follow()
    }
    private var isCatchingUp = false
    private var newest: UInt64 = 0
    func caughtUp() {
        isCatchingUp = false
        _ = takeMarks()
        last = max(last, newest)
        let open = open
        all = all.indices.lazy.filter { $0 == open || !self.all[$0].ran.running }.map { self.all[$0] }
        prune()
    }

    /// Back on the shell's own screen.
    private func follow() {
        guard !screen.onAlternate else { return }
        func followed(_ p: Place?) -> Place? {
            guard case .known = p else { return p }
            return point(p).flatMap(screen.anchor).map { .followed($0) }
        }
        for i in all.indices { (all[i].from, all[i].to) = (followed(all[i].from), followed(all[i].to)) }
    }
}

/// Finds in output where a program starts over on the screen.
struct ScreenBreaks {
    enum Kind {
        /// All that was on the screen is gone from it.
        case cleared
        /// The history is gone.
        case erased
        /// The cursor was put somewhere, and what comes now is printed there.
        case placed
        /// The terminal is as if it was new.
        case reset
        /// The alternate screen was entered or left.
        case switched
        /// A shell has said where it is.
        case marked
    }
    private enum State { case text, escape, sequence, report }
    private var state = State.text
    /// What stands between `ESC [` and the letter that ends it, or how the text after
    /// `ESC ]` begins.
    private var given: [UInt8] = []
    private var wasPlaced = false

    /// Where the next piece ends, and what has happened then.
    mutating func next(in raw: UnsafeRawBufferPointer, from start: Int) -> (end: Int, what: Kind?) {
        var i = start
        while i < raw.count {
            let b = raw[i]
            switch state {
            case .text:
                if b == 0x1B { state = .escape } else if wasPlaced {
                    wasPlaced = false
                    return (i, .placed)
                } else {
                    guard let p = memchr(raw.baseAddress! + i, 0x1B, raw.count - i) else { return (raw.count, nil) }
                    i = UnsafeRawPointer(p) - raw.baseAddress!
                    continue
                }
            case .escape:
                switch b {
                case 0x1B, 0x20...0x2F: break
                case UInt8(ascii: "["): state = .sequence; given.removeAll(keepingCapacity: true)
                case UInt8(ascii: "]"): state = .report; given.removeAll(keepingCapacity: true)
                case UInt8(ascii: "\\"):
                    state = .text
                    if isMark { return (i + 1, endMark()) }
                case UInt8(ascii: "c"):
                    (state, wasPlaced) = (.text, false)
                    return (i + 1, .reset)
                default: state = .text
                }
            case .sequence:
                switch b {
                case 0x1B: state = .escape
                case 0x40...0x7E:
                    state = .text
                    if let what = ended(b) { return (i + 1, what) }
                default: if given.count < 16 { given.append(b) }
                }
            case .report:
                switch b {
                case 0x1B: (state, isMark) = (.escape, given.elementsEqual("133;".utf8))
                case 0x07:
                    state = .text
                    if given.elementsEqual("133;".utf8) { return (i + 1, endMark()) }
                case 0x18, 0x1A: state = .text
                default: if given.count < 4 { given.append(b) }
                }
            }
            i += 1
        }
        return (raw.count, nil)
    }

    /// What ends in `ESC \` now is a mark.
    private var isMark = false
    private mutating func endMark() -> Kind {
        isMark = false
        return .marked
    }

    private mutating func ended(_ letter: UInt8) -> Kind? {
        switch letter {
        case UInt8(ascii: "H"), UInt8(ascii: "f"): wasPlaced = true
        case UInt8(ascii: "J"):
            let given = String(decoding: given, as: UTF8.self)
            if given == "3" { return .erased }
            let was = wasPlaced
            wasPlaced = false
            if given == "2" || given == "22" { return .cleared }
            return was && (given.isEmpty || given == "0") ? .placed : nil
        case UInt8(ascii: "h"), UInt8(ascii: "l"):
            guard ["?1049", "?1047", "?47"].contains(String(decoding: given, as: UTF8.self)) else { return nil }
            wasPlaced = false
            return .switched
        default: break
        }
        return nil
    }
}
