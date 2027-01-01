import CxCore
import CxNvim
import Foundation

/// A Neovim that is drawn here: what is on its screen, and what is said to it.
///
/// Its terminal is still there, and may be looked at elsewhere: on a phone, with
/// `cx attach`. Neovim gives each window as a grid of its own only when every
/// viewer can have that, so while a terminal looks on, this is a plain viewer
/// like it, of one grid. Alone it asks for all there is.
@MainActor
final class EditorModel {
    let screen = NvimScreen()
    var link: (any EditorWire)?
    /// Nil before it is known.
    private(set) var isShared: Bool?
    /// The lines of a notch of a wheel, as the user has them set.
    private(set) var wheelLines = 3
    /// Whether the picture is of the Neovim that is there now.
    private(set) var isShown = false

    var onChange: (NvimScreen.Changes) -> Void = { _ in }
    var onLink: (Cx.Link) -> Void = { _ in }
    /// How much room the windows have is to be worked out again.
    var onRoom: () -> Void = {}
    /// Something was copied on the other machine that it runs on.
    var onCopy: (String) -> Void = { _ in }
    /// It is over, or can't be drawn; then this says why.
    var onEnd: (String?) -> Void = { _ in }

    private var size = (columns: 80, rows: 24)
    /// It runs on another machine, with a clipboard of its own.
    var isAway = false
    private var isJoined = false, wasAlone = false, joins = 0
    /// How many rows the user gives the command line. With `override` Neovim
    /// leaves that line and messages to the viewer, and takes away their rows:
    /// for every viewer, and for good.
    private(set) var lineRows = 0
    private var knowsLineRows = false
    /// Whether there is a row of tabs, as far as is known before it is drawn.
    private(set) var tabsAtFirst: EditorTabRow = .none
    /// What comes is still said to the viewer it was before.
    private var isDeaf = false
    private var number = 0
    private var answers: [Int: (Result<NvimValue, NvimFailure>) -> Void] = [:]

    func connect(pane: UUID, host: String?, pixels: (UInt16, UInt16)) {
        isAway = host != nil
        link = EditorLink(pane: pane, host: host, here: CxServer.socketPath, size: cells(pixels)) { [weak self] in self?.hear($0) }
    }
    func close() {
        link?.stop()
        link = nil
    }
    /// Neovim is as small as the smallest that shows it, so it is let go of while
    /// this is out of sight.
    func rest(_ isOut: Bool) { link?.rest(isOut) }
    private func cells(_ px: (UInt16, UInt16)) -> Cx.Size {
        .init(cols: UInt16(clamping: size.columns), rows: UInt16(clamping: size.rows), xpix: px.0, ypix: px.1)
    }

    // MARK: What it says

    func hear(_ w: EditorLink.Word) {
        switch w {
        case .joined:
            // What was asked over the old connection is never answered.
            let open = answers.values
            answers = [:]
            joins += 1
            for a in open { a(.failure(.init("the connection was lost"))) }
            isShared = nil; isJoined = false; isDeaf = false; wasAlone = false
            onLink(.connected)
        case .viewers(let n):
            guard isShared != (n > 0) else { return }
            isShared = n > 0
            join()
        case .said(let all): for s in all { hear(s) }
        case .quiet(let is_): onLink(is_ ? .quiet : .connected)
        case .lost: onLink(.connecting)
        case .ended(let why):
            link = nil
            onEnd(why)
        }
    }
    private func hear(_ s: NvimWire.Said) {
        switch s {
        case .answer(let n, let r): answers.removeValue(forKey: n)?(r)
        case .events(let all):
            guard !isDeaf else { return }
            for e in all { screen.apply(e) }
            if let c = screen.take() {
                isShown = true
                // The messages stay; only Neovim is to go on.
                if c.contains(.held) { goPastMessages() }
                // Nothing is evaluated before that.
                if c.contains(.asked) {
                    call("nvim_eval", "0") { [weak self] _ in
                        self?.screen.answered()
                        self?.onChange([.commandLine, .notes])
                    }
                }
                onChange(c)
            }
        case .question(let n, _, _): link?.send(NvimWire.answer(n, .null))
        case .notice("conterm_copy", let v): if let s = v.first?.text { onCopy(s) }
        case .notice("conterm_line", let v): if let n = v.first?.integer { lineRows = min(max(n, 0), 20); onRoom() }
        case .notice: break
        }
    }

    /// Once more with other wishes. Neovim is never asked to change them for a
    /// viewer it has: it then loses count of who sees the whole screen, and the
    /// terminal stays empty for good.
    private func join() {
        joins += 1
        let isAlone = isShared == false, number = joins
        guard isAlone, !wasAlone else { return join(isAlone) }
        letGo(number) { [weak self] hasWaited in
            // First what room there will be, or all of it is drawn twice.
            guard let self else { return }
            lua(EditorScript.room) { [weak self] r in
                guard let self, joins == number else { return }
                if case .success(let v) = r {
                    guard v["minor"]?.integer ?? 0 >= 10 else { return onEnd("it is older than 0.10") }
                    lineRows = min(max(v["line"]?.integer ?? 0, 0), 20)
                    knowsLineRows = true
                    tabsAtFirst = [.none, .plain, .drawn([], [:])][min(max(v["tabs"]?.integer ?? 0, 0), 2)]
                }
                join(true)
                guard hasWaited else { return }
                call("nvim_exec2", "messages", .map(["output": true])) { [weak self] r in
                    guard let self, joins == number, case .success(let v) = r, let said = v["output"]?.text, !said.isEmpty else { return }
                    screen.apply(.message(NvimMessage(kind: "echo", text: NvimText(plain: said))))
                    onChange(.notes)
                }
            }
        }
    }
    /// A Neovim that had something to say as it started, such as a mistake in
    /// the user's configuration, waits for a key and answers nothing until then.
    /// It said it only to its terminal, so it is asked for once it goes on.
    private func letGo(_ number: Int, _ tries: Int = 0, _ then: @escaping (_ hasWaited: Bool) -> Void) {
        call("nvim_get_mode") { [weak self] r in
            guard let self, joins == number else { return }
            // Some versions don't call it blocking.
            guard case .success(let m) = r, let mode = m["mode"]?.text, mode.hasPrefix("r") else { return then(tries > 0) }
            // A question, as about a file that is open elsewhere, is for the user.
            // One that came up here can still be answered here.
            if mode == "r?", isShown {
                onChange([.commandLine, .notes])
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in self?.letGo(number, tries, then) }
                return
            }
            guard mode != "r?", tries < 100 else { return onEnd("it waits for an answer") }
            input(mode == "rm" ? "G" : "<CR>")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) { [weak self] in self?.letGo(number, tries + 1, then) }
        }
    }
    /// "Press ENTER", from versions before 0.12. A key that was typed ahead may
    /// have answered it by now, and Return would do something else.
    private func goPastMessages() {
        inOrder(.other { [weak self] done in
            guard let self else { return }
            let before = keysSent
            call("nvim_get_mode") { [weak self] r in
                if let self, keysSent == before, case .success(let m) = r, ["r", "rm"].contains(m["mode"]?.text) { send(keys: "<CR>") }
                done()
            }
        })
    }

    private func join(_ isAlone: Bool) {
        let number = joins
        wasAlone = isAlone
        onRoom()
        if isJoined {
            isDeaf = true
            call("nvim_ui_detach") { [weak self] _ in
                self?.isDeaf = false
                self?.screen.reset()
            }
        } else { screen.reset() }
        isJoined = true
        var wishes: [String: NvimValue] = ["rgb": true, "ext_linegrid": true]
        // It would leave all of these to the viewer anyway.
        if isAlone { for w in ["ext_multigrid", "override", "ext_cmdline", "ext_popupmenu", "ext_messages", "ext_tabline"] { wishes[w] = true } }
        call("nvim_ui_attach", .integer(size.columns), .integer(size.rows), .map(wishes)) { [weak self] r in
            if let self, joins == number, case .failure(let e) = r { onEnd(e.description) }
        }
        call("nvim_get_api_info") { [weak self] r in
            guard let self, joins == number, case .success(let v) = r, let channel = v[0].integer else { return }
            self.channel = channel
            lua(EditorScript.join, .integer(channel), .flag(isAlone), .flag(isAway), .integer(knowsLineRows ? lineRows : -1)) { [weak self] r in
                if case .success(let v) = r, let n = v["wheel"]?.integer { self?.wheelLines = max(1, n) }
            }
        }
        if let hasFocus { tell("nvim_ui_set_focus", .flag(hasFocus)) }
    }

    // MARK: What is said to it

    func call(_ method: String, _ arguments: NvimValue..., then: ((Result<NvimValue, NvimFailure>) -> Void)? = nil) {
        call(method, arguments, then: then)
    }
    private func call(_ method: String, _ arguments: [NvimValue], then: ((Result<NvimValue, NvimFailure>) -> Void)?) {
        guard let link else { then?(.failure(.init("there is no connection"))); return }
        guard let then else { return link.send(NvimWire.tell(method, arguments)) }
        number += 1
        answers[number] = then
        link.send(NvimWire.call(number, method, arguments))
    }
    func tell(_ method: String, _ arguments: NvimValue...) { call(method, arguments, then: nil) }
    func lua(_ code: String, _ arguments: NvimValue..., then: ((Result<NvimValue, NvimFailure>) -> Void)? = nil) {
        call("nvim_exec_lua", [.text(code), .list(arguments)], then: then)
    }

    /// Neovim takes keys at once and does everything else when it is at rest. So
    /// that what is typed right after ⌘V comes after it, one waits for the other.
    private var waiting: [Step] = [], steps = 0, isStepping = false
    private enum Step { case keys(String), other((_ isDone: @escaping () -> Void) -> Void) }
    private func inOrder(_ s: Step) {
        // A held key brings the same again and again.
        if case .keys(let new) = s, case .keys(let old) = waiting.last { waiting[waiting.count - 1] = .keys(old + new) } else { waiting.append(s) }
        if !isStepping { goOn() }
    }
    private func goOn() {
        isStepping = false
        while !waiting.isEmpty {
            switch waiting.removeFirst() {
            case .keys(let k):
                send(keys: k)
                link?.typed()
            case .other(let f):
                isStepping = true
                steps += 1
                let mine = steps, done = { [weak self] in
                    guard let self, isStepping, steps == mine else { return }
                    goOn()
                }
                // While it waits for an answer it does nothing else, and needs
                // the keys.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: done)
                return f(done)
            }
        }
    }

    private var keysSent = 0
    private func send(keys: String) {
        keysSent += 1
        tell("nvim_input", .text(keys))
    }

    /// Keys as Neovim writes them.
    func input(_ keys: String) { if !keys.isEmpty { inOrder(.keys(keys)) } }
    /// Text that isn't typed: nothing in it is a command.
    func paste(_ s: String) { inOrder(.other { [weak self] done in self?.call("nvim_paste", .text(s), true, -1) { _ in done() } }) }
    /// What a shortcut of the Mac does; see `EditorScript`.
    func act(_ name: String, _ arguments: NvimValue..., then: ((Result<NvimValue, NvimFailure>) -> Void)? = nil) {
        inOrder(.other { [weak self] done in
            self?.run(name, arguments) { r in
                then?(r)
                done()
            }
        })
    }
    /// The same at once, whatever was typed before.
    func run(_ name: String, _ arguments: NvimValue..., then: ((Result<NvimValue, NvimFailure>) -> Void)? = nil) { run(name, arguments, then: then) }
    private func run(_ name: String, _ arguments: [NvimValue], then: ((Result<NvimValue, NvimFailure>) -> Void)?) {
        call("nvim_exec_lua", [.text(EditorScript.call(name, channel)), .list(arguments)], then: then)
    }
    /// What Neovim calls this connection.
    private(set) var channel = 0

    func resize(columns: Int, rows: Int, pixels: (UInt16, UInt16)) {
        let new = (max(columns, 12), max(rows, 3))
        guard new != size else { return }
        size = new
        link?.resize(cells(pixels))
        if isJoined { tell("nvim_ui_try_resize", .integer(new.0), .integer(new.1)) }
    }
    /// Of several who look at it, the one who types has its height.
    func isTypedIn(pixels: (UInt16, UInt16)) { if isShared == true { link?.resize(cells(pixels)) } }

    private var hasFocus: Bool?
    func focus(_ on: Bool) {
        guard hasFocus != on else { return }
        hasFocus = on
        if isJoined { tell("nvim_ui_set_focus", .flag(on)) }
    }

    enum Mouse: String { case left, right, middle, wheel, move, x1, x2 }
    func mouse(_ b: Mouse, _ action: String, _ m: NvimKeys.Modifiers, grid: Int, row: Int, column: Int) {
        // With one grid it is told where on the screen.
        tell("nvim_input_mouse", .text(b.rawValue), .text(action), .text(m.letters), .integer(isShared == true ? 0 : grid), .integer(row), .integer(column))
    }
}
