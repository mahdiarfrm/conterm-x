import AppKit
import Testing
@testable import ContermX

/// A pane in a window nobody sees, with a program that shows what it is sent: the way from an event
/// of AppKit's through the library to the program, and back to the screen.
@MainActor
private final class Bench {
    let controller: Ghostty.SurfaceController
    let view = Ghostty.SurfaceView(frame: .zero)
    let window = Window(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600), styleMask: .borderless, backing: .buffered, defer: false)
    private let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cx-pane-\(UUID().uuidString)")

    final class Window: NSWindow { override var canBecomeKey: Bool { true } }

    /// `cat -v` writes `^[` for an escape and `^M` for a return. `first` is printed before it starts.
    init(_ config: String = "", first: String = "", script: String = "stty raw -echo; printf 'ready\\r\\n'; exec /bin/cat -v") async throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let program = folder.appendingPathComponent("program")
        try Data(first.utf8).write(to: folder.appendingPathComponent("first"))
        try "#!/bin/sh\ncat '\(folder.path)/first'\n\(script)\n".write(to: program, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        let app = try #require(Ghostty.App.shared ?? Ghostty.App())
        controller = Ghostty.SurfaceController(app: app)
        // The clipboard is the user's.
        controller.config = TerminalConfig(lines: TerminalConfig.lines("font-family = Menlo\ncopy-on-select = false\nwindow-padding-x = 8\nwindow-padding-y = 40,6\n" + config))
        controller.restoreEnvironment = ("SHELL", program.path)
        view.frame = window.contentLayoutRect
        window.contentView = view
        #expect(controller.start(view: view))
        // A click on a pane without the keyboard only gives it that.
        window.makeFirstResponder(view)
        try await wait { self.screen.contains("ready") }
    }
    isolated deinit {
        controller.forceFreeSurface()
        try? FileManager.default.removeItem(at: folder)
    }

    var screen: String { controller.text(from: 0, rows: 10_000, joins: true) }
    /// What came after `ready`.
    var got: String { (screen.components(separatedBy: "ready").last ?? "").trimmingCharacters(in: .newlines) }

    func wait(_ what: String = "", _ isSo: () -> Bool) async throws {
        for _ in 0..<300 {
            if isSo() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("still waiting for \(what): \(screen.debugDescription)")
    }
    func expect(_ s: String, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        try await wait(s) { got == s }
        #expect(got == s, sourceLocation: sourceLocation)
    }

    func press(_ characters: String, _ code: UInt16, _ mods: NSEvent.ModifierFlags = [], bare: String? = nil) {
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                 characters: characters, charactersIgnoringModifiers: bare ?? characters, isARepeat: false, keyCode: code)!
        view.keyDown(with: e)
    }
    /// The middle of a cell of what shows, from 0.
    func point(_ column: Double, _ row: Double) -> NSPoint {
        let i = controller.info!
        let p = NSPoint(x: Double(i.pad_x) + (column + 0.5) * Double(i.cell_width), y: Double(i.pad_y) + (row + 0.5) * Double(i.cell_height))
        return view.convert(p, to: nil)
    }
    func mouse(_ type: NSEvent.EventType, _ at: NSPoint, clicks: Int = 1, _ mods: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: at, modifierFlags: mods, timestamp: 0, windowNumber: window.windowNumber, context: nil,
                           eventNumber: 0, clickCount: clicks, pressure: 1)!
    }
    func drag(_ from: NSPoint, _ to: NSPoint) {
        view.mouseDown(with: mouse(.leftMouseDown, from))
        NSApplication.shared.sendEvent(mouse(.leftMouseDragged, to))
        view.mouseUp(with: mouse(.leftMouseUp, to))
    }
}

@MainActor
@Suite(.serialized, .timeLimit(.minutes(1))) struct PaneTests {
    @Test func typingArrives() async throws {
        let b = try await Bench()
        b.press("a", 0)
        b.press("A", 0, .shift, bare: "A")
        b.press("\r", 36)
        b.press("\u{7f}", 51)
        b.press("\u{1b}", 53)
        b.press("\u{3}", 8, .control, bare: "c")
        try await b.expect("aA^M^?^[^C")
    }

    @Test func arrowsFollowTheProgramsMode() async throws {
        let b = try await Bench()
        b.press("\u{F700}", 126, [.function, .numericPad])
        b.press("\u{F702}", 123, [.function, .numericPad, .shift])
        try await b.expect("^[[A^[[1;2D")
        let c = try await Bench(first: "\u{1b}[?1h")
        c.press("\u{F700}", 126, [.function, .numericPad])
        try await c.expect("^[OA")
    }

    @Test func optionIsAltWhenAskedFor() async throws {
        let b = try await Bench("macos-option-as-alt = true")
        b.press("∫", 11, .option, bare: "b")
        try await b.expect("^[b")
    }

    @Test func aBindingComesBeforeTheProgram() async throws {
        let b = try await Bench("keybind = super+backspace=text:\\x15\nkeybind = super+arrow_left=text:\\x01\nkeybind = ctrl+k=csi:1;2D")
        b.press("\u{7f}", 51, .command)
        b.press("\u{F702}", 123, [.command, .function, .numericPad])
        b.press("\u{b}", 40, .control, bare: "k")
        try await b.expect("^U^A^[[1;2D")
    }

    @Test func theKittyProtocol() async throws {
        let b = try await Bench(first: "\u{1b}[>1u")
        b.press("\r", 36, .shift)
        b.press("\u{1b}", 53)
        b.press("a", 0)
        try await b.expect("^[[13;2u^[[27ua")
    }

    @Test func composedTextArrivesOnce() async throws {
        let b = try await Bench()
        b.view.setMarkedText("´", selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(b.view.hasMarkedText())
        b.view.insertText("x", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(!b.view.hasMarkedText())
        try await b.expect("x")
    }

    @Test func pastesAreMarkedForThoseWhoAsk() async throws {
        let b = try await Bench(first: "\u{1b}[?2004h")
        b.controller.sendText("one\ntwo")
        b.controller.sendReturn()
        try await b.wait("the paste") { b.got.hasSuffix("^M") }
        #expect(b.got.hasPrefix("^[[200~one") && b.got.hasSuffix("two^[[201~^M"))
        let c = try await Bench()
        c.controller.typeText("raw\r")
        try await c.expect("raw^M")
    }

    @Test func whatIsWrittenEarlyIsKept() async throws {
        let b = try await Bench(script: "stty raw -echo; sleep 0.2; printf 'ready\\r\\n'; exec /bin/cat -v")
        try await b.expect("")
        b.controller.typeText("x")
        try await b.expect("x")
    }

    @Test func aDragSelects() async throws {
        let b = try await Bench(first: "one two three\r\nfour five six\r\n")
        b.drag(b.point(4, 0), b.point(3, 1))
        #expect(b.controller.selectedText.hasPrefix("two three\nfou"))
        let cells = try #require(b.controller.selectedCells)
        #expect(cells.from == (0, 4) && cells.to.row == 1)
        // A key takes it away.
        b.press("a", 0)
        #expect(!b.controller.hasSelection())
    }

    @Test func wordsAndLines() async throws {
        let b = try await Bench(first: "see src/main.swift:12 (now)\r\n")
        let p = b.point(6, 0)
        b.view.mouseDown(with: b.mouse(.leftMouseDown, p, clicks: 2)); b.view.mouseUp(with: b.mouse(.leftMouseUp, p, clicks: 2))
        #expect(b.controller.selectedText == "src/main.swift")
        b.view.mouseDown(with: b.mouse(.leftMouseDown, p, clicks: 3)); b.view.mouseUp(with: b.mouse(.leftMouseUp, p, clicks: 3))
        #expect(b.controller.selectedText.trimmingCharacters(in: .newlines) == "see src/main.swift:12 (now)")
        b.controller.performBindingAction("select_all")
        #expect(b.controller.selectedText.contains("(now)\nready"))
    }

    @Test func aPathIsForThePaneToOpen() async throws {
        let b = try await Bench(first: "see src/main.swift:12 (now)\r\n")
        var paths: [String] = []
        b.controller.onPath = { path, machine in paths.append(path); #expect(machine == nil) }
        let p = b.point(6, 0)
        func click(_ mods: NSEvent.ModifierFlags) {
            b.view.mouseMoved(with: b.mouse(.mouseMoved, p, clicks: 0, mods))
            b.view.mouseDown(with: b.mouse(.leftMouseDown, p, mods)); b.view.mouseUp(with: b.mouse(.leftMouseUp, p, mods))
        }
        click([])
        #expect(paths.isEmpty)
        click(.command)
        try await b.wait("the path") { !paths.isEmpty }
        #expect(paths == ["src/main.swift:12"])
    }

    @Test func clicksGoToAProgramThatWantsThem() async throws {
        let b = try await Bench(first: "\u{1b}[?1000h\u{1b}[?1006h")
        let p = b.point(4, 2)
        b.view.mouseDown(with: b.mouse(.leftMouseDown, p)); b.view.mouseUp(with: b.mouse(.leftMouseUp, p))
        try await b.expect("^[[<0;5;3M^[[<0;5;3m")
    }

    @Test func searchCountsFromTheNewest() async throws {
        let b = try await Bench(first: (1...200).map { "line \($0)\r\n" }.joined())
        var total: Int?, shown: Int?
        b.controller.onSearchTotal = { total = $0 }
        b.controller.onSearchSelected = { shown = $0 }
        b.controller.search("line 1")
        // 1, 10 to 19 and 100 to 199.
        try await b.wait("the matches") { total == 111 && shown == 1 }
        #expect(b.controller.isScrolledBack == false || b.controller.info!.offset < 30)
        b.controller.navigateSearch(next: true)
        try await b.wait("the second") { shown == 2 }
        b.controller.navigateSearch(next: false)
        b.controller.navigateSearch(next: false)
        try await b.wait("the last") { shown == 111 }
        #expect(b.controller.isScrolledBack)
        b.controller.endSearch()
        #expect(total == nil && shown == nil)
    }

    @Test func scrolling() async throws {
        let b = try await Bench(first: (1...200).map { "line \($0)\r\n" }.joined())
        var bar: (UInt64, UInt64, UInt64)?
        b.controller.onScrollbar = { bar = ($0, $1, $2) }
        let i = b.controller.info!
        b.controller.performBindingAction("scroll_page_fractional:-1")
        try await b.wait("a page") { bar?.1 == i.history - UInt64(i.rows) }
        #expect(bar?.0 == i.history + UInt64(i.rows) && bar?.2 == UInt64(i.rows))
        #expect(b.controller.isScrolledBack)
        b.controller.performBindingAction("scroll_to_top")
        #expect(b.controller.info?.offset == i.history)
        // Typing brings back what is typed.
        b.press("a", 0)
        #expect(b.controller.info?.offset == 0)
    }

    @Test func theProgramHasTheSizeThatShows() async throws {
        let b = try await Bench(script: "trap 'printf \"[%s]\" \"$(stty size)\"' WINCH; printf 'ready[%s]' \"$(stty size)\"; while :; do sleep 0.05; done")
        func size() -> String { let i = b.controller.info!; return "[\(i.rows) \(i.cols)]" }
        let i = b.controller.info!
        #expect(Int(i.cols) == Int((800 - 16) / i.cell_width) && Int(i.rows) == Int((600 - 46) / i.cell_height))
        try await b.wait("the first size") { b.got.hasSuffix(size()) }
        b.window.setContentSize(NSSize(width: 500, height: 300))
        b.view.pushSizeToSurface()
        try await b.wait("the second") { b.controller.info!.cols < i.cols && b.got.replacingOccurrences(of: "\n", with: "").hasSuffix(size()) }
        let small = b.controller.info!.cols
        b.controller.performBindingAction("increase_font_size:4")
        try await b.wait("the third") { b.controller.info!.cols < small && b.got.replacingOccurrences(of: "\n", with: "").hasSuffix(size()) }
        b.controller.performBindingAction("reset_font_size")
        try await b.wait("the second again") { b.controller.info!.cols == small }
    }

    @Test func whatAProgramSays() async throws {
        var said: [String] = []
        let b = try await Bench(script: "printf 'ready'; read x; printf '\\033]2;a title\\007\\033]9;a note\\007\\033]777;notify;head;body\\007\\033]9;4;1;40\\007\\033]133;C\\007'; sleep 0.1; printf '\\033]133;D;3\\007'; exec /bin/cat")
        b.controller.onTitleChange = { said.append("title " + $0) }
        b.controller.onAgentNotify = { said.append("note \($0)|\($1)") }
        b.controller.onAgentProgress = { said.append("progress \($0) \($1)") }
        b.controller.onCommandFinished = { said.append("done \($0) \($1 > 80_000_000)") }
        b.controller.typeText("\n")
        try await b.wait("the end") { said.count >= 5 }
        #expect(said == ["title a title", "note |a note", "note head|body", "progress 1 40", "done 3 true"])
    }

    @Test func theEndOfTheProgram() async throws {
        let b = try await Bench(script: "printf 'ready'; read x; exit 0")
        var isClosed = false
        b.controller.onClose = { isClosed = true }
        #expect(b.controller.hasLiveProcess)
        b.controller.typeText("\n")
        // Without a server there's nobody to say that it was meant to, so its last words stay.
        try await b.wait("the end") { b.got.contains("Press any key") }
        #expect(!b.controller.hasLiveProcess && !isClosed)
        b.press("a", 0)
        #expect(isClosed && b.controller.processExited)
    }

    @Test func aFloodDoesNotStopTheRest() async throws {
        let b = try await Bench(script: "printf 'ready\\r\\n'; seq 1 300000; echo over; exec /bin/cat")
        try await b.wait("the end of it") { b.controller.text(from: b.controller.info!.history, rows: 100, joins: true).contains("over") }
        #expect(b.controller.info!.history > 1000)
    }

    @Test func closingInTheMiddle() async throws {
        for _ in 0..<5 {
            let b = try await Bench(script: "printf ready; sleep 0.2; yes")
            try await b.wait("the flood") { b.controller.info!.history > 500 }
            b.controller.forceFreeSurface()
            #expect(b.controller.info == nil && !b.controller.hasLiveProcess)
            b.controller.draw()
            b.controller.sendText("late")
            b.press("a", 0)
        }
    }
}
