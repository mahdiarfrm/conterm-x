import CxCore
import Foundation

/// The terminals that show a pane. All show the same, as wide as the narrowest
/// and as high as the one in use. Those that can't, for being too low or too
/// slow, are sent pictures of the screen instead of what the program prints.
///
/// One that draws the program itself, over a stream of the program's own, has a
/// say in the size like the others and is sent nothing of the terminal. The
/// program may leave its terminal empty while nobody looks at it, so such a
/// viewer is told how many do.
final class Viewers {
    private struct Viewer {
        let client: Client
        var size: Cx.Size
        /// Draws the program itself.
        var isApart = false
        /// Has fewer rows than the pane. What the program prints would be
        /// scrambled there.
        var isLow = false
        /// Reads slower than the program prints. It gets everything anew once
        /// the program is quiet.
        var isBehind = false
        /// Was asked for the mouse by the server, not by the program. Some of what
        /// it reports can still be on its way once it follows again.
        var tellsOfMouse = false
        /// The button is down with which it took the pane. That click was for the
        /// window, and the program hears nothing of its end either.
        var holdsButton = false
        var follows: Bool { !isLow && !isBehind && !isApart }
        var isPictured: Bool { !follows && !isApart }
        var pending: Int { client.writer.pending }
    }
    /// The last is the one in use: it answers the program's questions, which
    /// two would answer twice.
    private var all: [Viewer] = []
    /// Those whose window is out of sight, with what the screen was when it went.
    /// They keep their connection, so that it is there at once when they are back,
    /// and have no say and get no output until then.
    private var resting: [(viewer: Viewer, change: Int)] = []
    /// Counts what changes the screen, seen or not.
    private var changes = 0
    private let screen: Screen

    /// The size of the pane, which they decide together.
    var size: () -> Cx.Size = { .init(cols: 80, rows: 24, xpix: 0, ypix: 0) }
    var onSize: (Cx.Size) -> Void = { _ in }
    /// See `Screen.replay`.
    var away: () -> (dial: SSHDial, folder: String?)? = { nil }
    /// The program may go on printing.
    var onRoom: () -> Void = {}
    /// Whether it has to wait until they have read more.
    private(set) var areFull = false

    init(of screen: Screen) { self.screen = screen }

    var count: Int { all.count }
    var isEmpty: Bool { all.isEmpty }
    /// Whether what the program asks reaches a terminal that will answer. With
    /// none, or with one that is behind and hasn't seen the question, the
    /// server answers.
    var answers: Bool { all.last.map { !$0.isBehind && !$0.isApart } ?? false }

    func rests(_ c: Client) -> Bool { resting.contains { $0.viewer.client === c } }

    private func index(_ c: Client) -> Int? { all.firstIndex { $0.client === c } }

    // MARK: Coming and going

    func add(_ new: Client, size: Cx.Size, apart: Bool = false) {
        all.removeAll { $0.client === new }
        resting.removeAll { $0.viewer.client === new }
        defer { tellTerminals() }
        // The last is the one in use, which a guest never is.
        all.insert(Viewer(client: new, size: size, isApart: apart), at: new.guest == nil ? all.count : 0)
        let before = self.size()
        fit()
        if apart { return }
        new.writer.onDrain = { [weak self, weak new] in
            guard let self else { return }
            if let new, new.writer.pending == 0, let i = index(new), all[i].isBehind {
                picture()
                catchUp()
            }
            if !all.contains(where: { $0.follows && $0.pending >= Pane.lowWater }) { letGo() }
        }
        letGo()
        show(new, rows: size.rows, since: before)
    }

    /// Everything there is, for one that has just come. `before`: the size then.
    /// `over`: what makes a terminal empty that shows something else.
    private func show(_ c: Client, rows: UInt16, since before: Cx.Size, over empty: Data = Data()) {
        let replay = screen.replay(rows: rows, away: away())
        // Half a sequence can't be closed: its end comes with the next output.
        guard !screen.midSequence else { return c.send(.output, empty + replay) }
        // Shown in one go. Else the terminal is seen to fill, and then, if the
        // pane has another size now, to be drawn anew by the program.
        c.send(.output, empty + Self.hold + replay)
        if size() == before { c.send(.output, Self.release) } else { settle(c) }
    }
    private static let hold = Data("\u{1b}[?2026h".utf8), release = Data("\u{1b}[?2026l".utf8)

    /// Lets one that has just come show what it has, once the program has drawn
    /// itself at the new size: quiet after that, or with nothing to draw. Not
    /// later than a terminal would by itself.
    private func settle(_ c: Client, since: Date = Date(), hasDrawn: Bool = false) {
        let before = shown
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.04) { [weak self, weak c] in
            guard let self, let c, index(c) != nil else { return }
            let waited = Date().timeIntervalSince(since), isQuiet = shown == before
            if !screen.midSequence, isQuiet && (hasDrawn || waited > 0.14) || waited > 0.35 { c.send(.output, Self.release) }
            else if waited < 0.9 { settle(c, since: since, hasDrawn: hasDrawn || !isQuiet) }
        }
    }

    /// Its window went out of sight.
    func rest(_ c: Client) {
        guard c.guest == nil, let i = index(c) else { return }
        // One that doesn't have what is on the screen gets it once it is back.
        let v = all[i], isWhole = v.isApart || v.follows && !screen.midSequence
        resting.append((v, isWhole ? changes : -1))
        all.remove(at: i)
        fit()
        letGo()
        tellTerminals()
    }

    /// It is back. What it has is still right if nothing was printed meanwhile.
    func wake(_ c: Client, _ size: Cx.Size?) {
        guard let i = resting.firstIndex(where: { $0.viewer.client === c }) else { return }
        var (v, change) = resting.remove(at: i)
        let before = self.size()
        if let size { v.size = size }
        v.isLow = false
        v.isBehind = false
        all.append(v)
        let isSame = change == changes
        fit()
        tellTerminals()
        guard !v.isApart, all.last?.isLow == false, !isSame else { return }
        show(c, rows: v.size.rows, since: before, over: Self.empty)
    }
    private static let empty = Data("\u{1b}c\u{1b}[3J".utf8)

    /// The screen is another than it was, for those who didn't see it.
    func hasChanged() { changes &+= 1 }

    func remove(_ c: Client) {
        resting.removeAll { $0.viewer.client === c }
        guard let i = index(c) else { return }
        all.remove(at: i)
        fit()
        letGo()
        tellTerminals()
    }

    // MARK: Those that draw the program themselves

    private var terminals = 0
    private func tellTerminals() {
        terminals = all.count { !$0.isApart } + (isGlancing ? 1 : 0)
        let d = withUnsafeBytes(of: Int32(terminals).littleEndian) { Data($0) }
        for v in all where v.isApart && toldTerminals[ObjectIdentifier(v.client)] != terminals { v.client.send(.viewers, d) }
        toldTerminals = Dictionary(uniqueKeysWithValues: all.filter(\.isApart).map { (ObjectIdentifier($0.client), terminals) })
    }
    private var toldTerminals: [ObjectIdentifier: Int] = [:]

    /// Until when somebody without a terminal of theirs reads the screen.
    private var glance = Date.distantPast
    private var isGlancing = false
    /// Has the program draw its terminal for who is about to read what is on the
    /// screen, and says when it has. At once if it is drawn anyway.
    func look(_ then: @escaping () -> Void) {
        guard all.contains(where: \.isApart), !all.contains(where: { !$0.isApart }) else { return then() }
        glance = Date(timeIntervalSinceNow: 3)
        guard !isGlancing else { return then() }
        isGlancing = true
        let before = shown
        tellTerminals()
        endGlance()
        awaitDrawing(before, Date(), then)
    }
    private func endGlance() {
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0.1, glance.timeIntervalSinceNow)) { [weak self] in
            guard let self else { return }
            guard glance.timeIntervalSinceNow <= 0 else { return endGlance() }
            isGlancing = false
            tellTerminals()
        }
    }
    /// Until it has printed something and is quiet. It may have nothing to
    /// print, or be busy.
    private func awaitDrawing(_ before: Int, _ since: Date, _ then: @escaping () -> Void) {
        let now = shown
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in
            guard let self else { return then() }
            let waited = -since.timeIntervalSinceNow
            if shown != before && shown == now && !screen.midSequence || waited > 0.6 { then() } else { awaitDrawing(before, since, then) }
        }
    }

    /// There will be no more to see.
    func end(_ status: Int32) {
        for i in all.indices where all[i].isBehind {
            all[i].isBehind = false
            if all[i].follows { redraw(all[i]) }
        }
        // Each takes itself out as it closes.
        let gone = all + resting.map(\.viewer)
        all = []
        resting = []
        for v in gone {
            // Its terminal may be one that goes on without this.
            if v.isLow, v.tellsOfMouse { v.client.send(.output, Self.noMouse) }
            v.client.send(.exit, withUnsafeBytes(of: status.littleEndian) { Data($0) })
            v.client.closeAfterFlush()
        }
    }

    // MARK: The one in use

    /// Its window changed, so someone is at it.
    func resize(_ s: Cx.Size, for c: Client) {
        if let i = resting.firstIndex(where: { $0.viewer.client === c }) { return resting[i].viewer.size = s }
        if let i = index(c) { all[i].size = s }
        if !use(c) { fit() }
    }

    /// What the program gets of what was typed at one, or of its answer to a
    /// program's question. Nil when that one has nothing to say now.
    func takes(_ d: Data, from c: Client) -> Data? {
        guard c.guest == nil, let i = index(c) else { return d }
        var d = d
        if all[i].tellsOfMouse {
            if all[i].isLow || !screen.takesMouse {
                let m = MouseReports(in: d)
                if let isDown = m.isDown { all[i].holdsButton = isDown }
                // A click or the wheel says as much as a key that somebody is at it.
                if m.hasDeed { use(c) }
                d = m.rest
            } else if all[i].holdsButton {
                let m = MouseReports.afterRelease(d)
                if m.isOver { all[i].holdsButton = false }
                d = m.rest
            } else { all[i].tellsOfMouse = false }
            guard !d.isEmpty else { return nil }
        }
        guard all.count > 1, all.last?.client !== c else { return d }
        if Pane.isAnswer(d) || Pane.isMotion(d) { return nil }
        // Whoever types has it from now on.
        use(c)
        return d
    }

    /// False if it was already, or can't be.
    @discardableResult
    private func use(_ c: Client) -> Bool {
        guard c.guest == nil, all.last?.client !== c, let i = index(c) else { return false }
        let v = all.remove(at: i), before = size()
        all.append(v)
        fit()
        // It showed the pane at another height, with its lines elsewhere.
        if size().rows != before.rows, !v.isLow, !v.isApart, let now = all.last { redraw(now) }
        return true
    }

    private func fit() {
        // Guests see it as it is, whatever they look at it with.
        let own = all.filter { $0.client.guest == nil }.map(\.size)
        if var s = own.last {
            for o in own where o.cols < s.cols { s.cols = o.cols; s.xpix = o.xpix }
            onSize(s)
        }
        let size = size()
        for i in all.indices where !all[i].isApart {
            // Only a guest can be narrower: what doesn't fit is left out rather
            // than put on the next line.
            let isLow = all[i].size.rows < size.rows || all[i].size.cols < size.cols
            guard isLow != all[i].isLow else { continue }
            all[i].isLow = isLow
            // Reset, it reports no mouse and no focus for a program it doesn't
            // show. There is nothing to scroll in a picture, and no key is needed
            // to say that somebody wants to: it reports clicks and the wheel here.
            all[i].tellsOfMouse = isLow && all[i].client.guest == nil || all[i].tellsOfMouse
            if isLow { all[i].client.send(.output, Data("\u{1b}c\u{1b}[3J\u{1b}[?7l".utf8) + (all[i].tellsOfMouse ? Self.mouse : Data())) } else { redraw(all[i]) }
        }
        picture()
    }

    private static let mouse = Data("\u{1b}[?1000h\u{1b}[?1006h".utf8), noMouse = Data("\u{1b}[?1000l\u{1b}[?1006l".utf8)

    // MARK: What they are sent

    /// What the program printed, which is on the screen already.
    func show(_ part: UnsafeRawBufferPointer) {
        if all.isEmpty { hasChanged() } else { show(Data(part)) }
    }
    func show(_ d: Data) {
        hasChanged()
        shown &+= 1
        for v in all where v.follows { v.client.send(.output, d) }
        picture()
        holdBack()
    }
    /// Counts what they were sent, to tell when the program is quiet.
    private var shown = 0

    /// Everything anew, for a terminal that has shown something else. One that
    /// is behind gets that anyway once it has caught up.
    private func redraw(_ v: Viewer) {
        if !v.isBehind { v.client.send(.output, Self.empty + screen.replay(rows: v.size.rows, away: away())) }
    }

    private var isPicturing = false
    /// Shows the end of the screen to those that don't follow. At most so often:
    /// nobody types there.
    private func picture() {
        guard !isPicturing, all.contains(where: \.isPictured) else { return }
        isPicturing = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
            guard let self else { return }
            isPicturing = false
            // One that hasn't drawn the last yet gets the next. One that is
            // behind says when it has room: it may never.
            var waits = false
            for v in all where v.isPictured {
                if v.pending == 0 { v.client.send(.output, screen.picture(rows: Int(v.size.rows))) } else if !v.isBehind { waits = true }
            }
            if waits { picture() }
        }
    }

    // MARK: Slow ones

    /// A program printing faster than the screen can draw waits, exactly as it
    /// would on a terminal of its own. It doesn't wait long for one terminal
    /// while another keeps up, nor for one that has stopped reading, nor for
    /// somebody who only looks on.
    private func holdBack() {
        guard !areFull, all.contains(where: { $0.follows && $0.pending > Pane.highWater }) else { return }
        areFull = true
        pauses += 1
        // Any terminal can be slow for a moment.
        review(pauses, after: 0.05, [:])
    }
    /// Tells one pause from the next.
    private var pauses = 0

    /// Looks at who keeps the program waiting. `before` is what each had yet to
    /// read the last time.
    private func review(_ pause: Int, after delay: Double, _ before: [ObjectIdentifier: Int]) {
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            guard let self, areFull, pauses == pause else { return }
            let isSlow = { (v: Viewer) in v.follows && v.pending >= Pane.lowWater }
            let left = Dictionary(uniqueKeysWithValues: all.filter(isSlow).map { (ObjectIdentifier($0.client), $0.pending) })
            let othersKeepUp = all.contains { $0.follows && !isSlow($0) }
            for i in all.indices where isSlow(all[i]) {
                let c = all[i].client
                guard othersKeepUp || c.guest != nil || before[ObjectIdentifier(c)] == left[ObjectIdentifier(c)] else { continue }
                all[i].isBehind = true
                c.send(.output, Data("\u{1b}c\u{1b}[3J".utf8))
                catchUp()
            }
            if all.contains(where: isSlow) { review(pause, after: 2, left) } else { letGo() }
        }
    }

    private var isCatchingUp = false
    /// Not while the program still prints a lot: the whole history again and
    /// again would keep a slow terminal behind for good.
    private func catchUp() {
        guard !isCatchingUp, all.contains(where: \.isBehind) else { return }
        isCatchingUp = true
        let before = shown
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            isCatchingUp = false
            guard shown == before else { return catchUp() }
            for i in all.indices where all[i].isBehind && all[i].pending == 0 {
                all[i].isBehind = false
                if all[i].follows { redraw(all[i]) }
            }
        }
    }

    /// The program needn't wait any longer.
    func letGo() {
        guard areFull else { return }
        areFull = false
        onRoom()
    }
}
