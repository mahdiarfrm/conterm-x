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
    /// Something was copied on the other machine that it runs on.
    var onCopy: (String) -> Void = { _ in }
    /// It is over, or can't be drawn; then this says why.
    var onEnd: (String?) -> Void = { _ in }

    private var size = (columns: 80, rows: 24)
    /// It runs on another machine, with a clipboard of its own.
    var isAway = false
    private var isJoined = false, wasAlone = false
    /// How many rows the user gives the command line.
    private var line = NvimValue.null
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
            for a in open { a(.failure(.init("the connection was lost"))) }
            isShared = nil; isJoined = false; isDeaf = false; wasAlone = false
            onLink(.connected)
        case .viewers(let n):
            guard isShared != (n > 0) else { return }
            isShared = n > 0
            join()
        case .said(let all): for s in all { hear(s) }
        case .lost: onLink(.lost)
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
            if let c = screen.take() { isShown = true; onChange(c) }
        case .question(let n, _, _): link?.send(NvimWire.answer(n, .null))
        case .notice(let what, let v): if what == "conterm_copy", let s = v.first?.text { onCopy(s) }
        }
    }

    /// Once more with other wishes. Neovim is never asked to change them for a
    /// viewer it has: it then loses count of who sees the whole screen, and the
    /// terminal stays empty for good.
    private func join() {
        let isAlone = isShared == false
        // With `override` Neovim leaves the command line and messages to the
        // viewer, and takes away their rows: for every viewer, and for good.
        if !wasAlone { call("nvim_get_option_value", "cmdheight", .map([:])) { [weak self] in if case .success(let v) = $0 { self?.line = v } } }
        wasAlone = isAlone
        if isJoined {
            isDeaf = true
            call("nvim_ui_detach") { [weak self] _ in
                self?.isDeaf = false
                self?.screen.reset()
            }
        } else { screen.reset() }
        isJoined = true
        var wishes: [String: NvimValue] = ["rgb": true, "ext_linegrid": true]
        if isAlone { wishes["ext_multigrid"] = true; wishes["override"] = true }
        call("nvim_ui_attach", .integer(size.columns), .integer(size.rows), .map(wishes)) { [weak self] r in
            if case .failure(let e) = r { self?.onEnd(e.description) }
        }
        call("nvim_get_api_info") { [weak self] r in
            guard let self, case .success(let v) = r, let channel = v[0].integer else { return }
            lua(EditorScript.join, .integer(channel), .flag(isAlone), .flag(isAway), line) { [weak self] r in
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

    /// Keys as Neovim writes them.
    func input(_ keys: String) { if !keys.isEmpty { tell("nvim_input", .text(keys)) } }
    /// Text that isn't typed: nothing in it is a command.
    func paste(_ s: String) { tell("nvim_paste", .text(s), true, -1) }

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
