import AppKit
import CxNvim

/// Keys, the mouse and the trackpad, in Neovim's words.
extension EditorView {
    // MARK: Keys

    private static let named: [UInt16: String] = [
        36: "CR", 76: "kEnter", 48: "Tab", 51: "BS", 53: "Esc", 117: "Del", 123: "Left", 124: "Right", 125: "Down", 126: "Up",
        115: "Home", 119: "End", 116: "PageUp", 121: "PageDown", 114: "Help",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8", 101: "F9", 109: "F10", 103: "F11", 111: "F12",
        105: "F13", 107: "F14", 113: "F15", 106: "F16", 64: "F17", 79: "F18", 80: "F19", 90: "F20",
    ]
    static func modifiers(_ f: NSEvent.ModifierFlags) -> NvimKeys.Modifiers {
        var m: NvimKeys.Modifiers = []
        if f.contains(.shift) { m.insert(.shift) }
        if f.contains(.control) { m.insert(.control) }
        if f.contains(.option) { m.insert(.option) }
        if f.contains(.command) { m.insert(.command) }
        return m
    }
    /// Whether ⌥ is a modifier with this key, or types another character. Which
    /// of the two keys it is, is in the bits that belong to the device.
    private static func isAlt(_ f: NSEvent.ModifierFlags) -> Bool {
        guard f.contains(.option) else { return false }
        return switch UserConfigStore.read(key: "macos-option-as-alt") {
        case "false": false
        case "left": f.rawValue & 0x20 != 0
        case "right": f.rawValue & 0x40 != 0
        default: true
        }
    }

    override func keyDown(with event: NSEvent) {
        // As in a terminal: apps that arrange windows have these.
        if event.keyCode == 36 || event.keyCode == 76, event.modifierFlags.contains(.command) { return }
        model.isTypedIn(pixels: pixels)
        if isForOutput(event) { return }
        hasTyped()
        NSCursor.setHiddenUntilMouseMoves(true)
        // What an input method has begun, it goes on with.
        if !marked.isEmpty { return compose(event) }
        if let k = Self.key(event) {
            if event.modifierFlags.contains(.command) { return model.act("command", .text(k)) }
            return model.input(k)
        }
        compose(event)
    }
    private func compose(_ event: NSEvent) {
        isTyping = true
        ending = marked.isEmpty ? nil : event
        interpretKeyEvents([event])
        ending = nil
        isTyping = false
    }

    /// Nil for one that types text, which the input method is asked for.
    static func key(_ e: NSEvent) -> String? {
        let flags = e.modifierFlags, isAlt = isAlt(flags)
        var m = modifiers(flags)
        if !isAlt { m.remove(.option) }
        if let name = named[e.keyCode] { return NvimKeys.named(name, m) }
        guard !m.isDisjoint(with: [.control, .option, .command]) else { return nil }
        let shift = flags.intersection(.shift)
        var c = e.characters(byApplyingModifiers: shift) ?? e.charactersIgnoringModifiers ?? ""
        // A shortcut on a keyboard of another script is that of the Latin letter
        // on the key.
        if !c.unicodeScalars.allSatisfy(\.isASCII) { c = e.characters(byApplyingModifiers: shift.union(.command)) ?? c }
        guard let first = c.unicodeScalars.first, first.value >= 0x20, first.value != 0x7F, !(0xF700...0xF8FF).contains(first.value) else { return nil }
        // ⌃⇧p is a key of its own, ⌃P is ⌃p.
        if m.contains(.control), m.contains(.shift) { c = c.uppercased() } else if m.contains(.control) { c = c.lowercased() }
        return NvimKeys.typed(c, m)
    }

    /// The keys that every Mac app has. The user's own mapping of one goes
    /// first.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard window?.firstResponder === self, event.type == .keyDown else { return false }
        let flags = event.modifierFlags.intersection([.command, .shift, .control, .option])
        guard flags == .command || flags == [.command, .shift] else { return false }
        var c = event.charactersIgnoringModifiers?.lowercased() ?? ""
        // As in `key`, for a keyboard of another script.
        if !c.unicodeScalars.allSatisfy(\.isASCII) { c = event.characters(byApplyingModifiers: .command)?.lowercased() ?? c }
        switch (c, flags == .command) {
        case ("c", true): copy(nil)
        case ("x", true): cut(nil)
        case ("v", true): paste(nil)
        case ("a", true): selectAll(nil)
        case ("s", true): model.act("command", "<D-s>", "save")
        case ("z", true): undo(nil)
        case ("z", false): redo(nil)
        default: return false
        }
        return true
    }

    // MARK: Clipboard and the Edit menu

    @objc func copy(_ sender: Any?) { take("selected") }
    @objc func cut(_ sender: Any?) { take("cut") }
    private func take(_ what: String) {
        model.act(what) { [weak self] r in
            guard let self else { return }
            if case .success(let v) = r, let s = v.text { self.keep(s) }
        }
    }
    private func keep(_ s: String) {
        guard !s.isEmpty else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(s, forType: .string)
        onClip(false, s)
    }
    /// What Neovim copied on another machine. That one never gets to read what
    /// is on this Mac's clipboard: ⌘V hands it over.
    func keepFromAway(_ s: String) {
        // Of several who look on, it is for the one who works in it.
        guard hasFocus, UserConfigStore.read(key: "clipboard-write").map({ $0 == "allow" }) ?? true else { return }
        keep(s)
    }
    @objc func paste(_ sender: Any?) {
        guard let s = NSPasteboard.general.string(forType: .string), !s.isEmpty else { return }
        model.paste(s)
        onClip(true, s)
    }
    override func selectAll(_ sender: Any?) { model.act("command", "<D-a>", "all") }
    @objc func undo(_ sender: Any?) { model.act("undo", false) }
    @objc func redo(_ sender: Any?) { model.act("undo", true) }

    // MARK: Mouse

    /// The cell under the pointer. Beyond the edges it is the nearest.
    private func cell(_ e: NSEvent) -> (row: Int, column: Int) {
        let p = convert(e.locationInWindow, from: nil), c = painter.font.cellSize, all = model.screen.grids[1]
        return (min(max(Int(((p.y - top) / c.height).rounded(.down)), 0), max(0, (all?.rows.count ?? 1) - 1)),
                min(max(Int(((p.x - Self.inset.left) / c.width).rounded(.down)), 0), max(0, (all?.columns ?? 1) - 1)))
    }
    /// The window at a cell, and the cell in that. Between windows it is the
    /// whole screen.
    private func target(_ at: (row: Int, column: Int)) -> (grid: Int, row: Int, column: Int) {
        guard model.isShared == false else { return (1, at.row, at.column) }
        return model.screen.hit(row: at.row, column: at.column) ?? (1, at.row, at.column)
    }
    private func press(_ b: EditorModel.Mouse, _ e: NSEvent) {
        hasTyped()
        if clicksTabs(e, b == .left ? "l" : b == .middle ? "m" : "") { return }
        let t = target(cell(e))
        pressed = (b, t.grid)
        lastCell = (t.row, t.column)
        model.mouse(b, "press", Self.modifiers(e.modifierFlags), grid: t.grid, row: t.row, column: t.column)
    }
    /// A drag belongs to the window it began in, wherever it goes.
    private func inPressed(_ e: NSEvent) -> (grid: Int, row: Int, column: Int)? {
        guard let pressed else { return nil }
        let at = cell(e)
        guard pressed.grid != 1, let g = model.screen.grids[pressed.grid] else { return (1, at.row, at.column) }
        let o = model.screen.origin(of: pressed.grid)
        return (pressed.grid, min(max(at.row - Int(o.row), 0), g.rows.count - 1), min(max(at.column - Int(o.column), 0), g.columns - 1))
    }
    private func drag(_ e: NSEvent) {
        guard let pressed, let t = inPressed(e), lastCell.map({ $0 != (t.row, t.column) }) ?? true else { return }
        lastCell = (t.row, t.column)
        model.mouse(pressed.button, "drag", Self.modifiers(e.modifierFlags), grid: t.grid, row: t.row, column: t.column)
    }
    private func release(_ e: NSEvent) {
        guard let p = pressed, let t = inPressed(e) else { return }
        pressed = nil
        model.mouse(p.button, "release", Self.modifiers(e.modifierFlags), grid: t.grid, row: t.row, column: t.column)
    }

    override func mouseDown(with e: NSEvent) {
        onActivate()
        window?.makeFirstResponder(self)
        // ⌃ and a click is the other button on a Mac.
        if e.modifierFlags.contains(.control) { askForMenu(target(cell(e)), e) } else { press(.left, e) }
    }
    override func mouseDragged(with e: NSEvent) { drag(e) }
    override func mouseUp(with e: NSEvent) { release(e) }
    override func rightMouseDown(with e: NSEvent) {
        onActivate()
        window?.makeFirstResponder(self)
        if !clicksTabs(e, "r") { askForMenu(target(cell(e)), e) }
    }
    override func otherMouseDown(with e: NSEvent) { press(e.buttonNumber == 3 ? .x1 : e.buttonNumber == 4 ? .x2 : .middle, e) }
    override func otherMouseDragged(with e: NSEvent) { drag(e) }
    override func otherMouseUp(with e: NSEvent) { release(e) }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .iBeam) }

    // MARK: Scrolling

    /// Two fingers that move a window.
    struct Pull {
        var grid: Int
        /// Once it is clear which way they go, the other is left alone.
        var isSideways: Bool?
        /// Lines that were asked for and may still come, down as positive.
        var asked = 0
        /// Columns, or lines while a terminal looks on, that make no whole one yet.
        var rest = 0.0
        var number: Int
    }

    override func scrollWheel(with e: NSEvent) {
        guard e.hasPreciseScrollingDeltas else { return notch(e) }
        if e.phase == .began || pull == nil && (e.phase == .changed || !e.momentumPhase.isEmpty) { begin(e) }
        guard var p = pull else { return }
        let c = painter.font.cellSize, dx = e.scrollingDeltaX, dy = e.scrollingDeltaY
        if p.isSideways == nil, dx != 0 || dy != 0 { p.isSideways = abs(dx) > abs(dy) }
        if p.isSideways == true { slide(&p, -dx / c.width, e) } else if model.isShared == false { draw(&p, -dy / c.height, e) } else { stepLines(&p, -dy / c.height, e) }
        pull = p
        if e.phase == .cancelled || e.momentumPhase == .ended { return letGo(p.number) }
        // Whether it goes on by itself is known only a moment later.
        if e.phase == .ended { DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { [weak self] in self?.letGo(p.number, unlessItRolls: true) } }
        if !e.momentumPhase.isEmpty { rolls = p.number }
    }
    private func begin(_ e: NSEvent) {
        if let p = pull { letGo(p.number) }
        pulls += 1
        let t = target(cell(e))
        pull = Pull(grid: t.grid, number: pulls)
    }
    /// Out of sight it hears nothing of the fingers any more.
    func letGoOfPull() { if let pull { letGo(pull.number) } }
    private func letGo(_ n: Int, unlessItRolls: Bool = false) {
        guard let p = pull, p.number == n, !(unlessItRolls && rolls == n) else { return }
        grids[p.grid]?.finger = nil
        pull = nil
        run()
    }

    /// Follows the fingers to the point. Whole lines come from Neovim, and what
    /// is between two of them from what is there already.
    private func draw(_ p: inout Pull, _ rows: Double, _ e: NSEvent) {
        guard p.grid != 1, let l = grids[p.grid], let g = model.screen.grids[p.grid], rows != 0 else { return }
        let finger = (l.finger ?? l.scroll.value) + rows
        l.finger = finger
        run()
        let coming = Double(g.scrolled + p.asked)
        let more = rows > 0 ? max(0, Int((finger - coming).rounded(.up))) : min(0, Int((finger - coming).rounded(.down)))
        guard more != 0 else { return }
        p.asked += more
        let at = cell(e), o = model.screen.origin(of: p.grid), grid = p.grid, number = p.number
        for _ in 0..<min(abs(more), 400) {
            model.mouse(.wheel, more > 0 ? "down" : "up", Self.modifiers(e.modifierFlags), grid: p.grid, row: max(0, at.row - Int(o.row)), column: max(0, at.column - Int(o.column)))
        }
        // Answered once all of that is drawn.
        model.call("nvim_command", "redraw") { [weak self] _ in self?.arrived(more, grid, number) }
    }
    private func arrived(_ lines: Int, _ grid: Int, _ number: Int) {
        guard pull?.number == number, pull?.grid == grid else { return }
        pull!.asked -= lines
        guard pull!.asked == 0, let l = grids[grid], let g = model.screen.grids[grid], let finger = l.finger else { return }
        // It went no further: this is the end of the file, or its beginning.
        if lines > 0, finger > Double(g.scrolled) { l.finger = Double(g.scrolled) }
        if lines < 0, finger < Double(g.scrolled) { l.finger = Double(g.scrolled) }
    }

    private func wheel(_ way: String, _ times: Int, _ grid: Int, _ e: NSEvent) {
        let at = cell(e), o = grid == 1 ? (0, 0) : model.screen.origin(of: grid)
        for _ in 0..<min(times, 200) {
            model.mouse(.wheel, way, Self.modifiers(e.modifierFlags), grid: grid, row: max(0, at.row - Int(o.0)), column: max(0, at.column - Int(o.1)))
        }
    }
    private func slide(_ p: inout Pull, _ columns: Double, _ e: NSEvent) {
        // One event is six columns unless it was set otherwise for this view.
        let one = model.isShared == false ? 1.0 : 6.0
        p.rest += columns / one
        let n = Int(p.rest)
        p.rest -= Double(n)
        if n != 0 { wheel(n > 0 ? "right" : "left", abs(n), p.grid, e) }
    }
    private func stepLines(_ p: inout Pull, _ rows: Double, _ e: NSEvent) {
        p.rest += rows / Double(model.wheelLines)
        let n = Int(p.rest)
        p.rest -= Double(n)
        if n != 0 { wheel(n > 0 ? "down" : "up", abs(n), p.grid, e) }
    }
    /// A wheel that clicks: as many lines as are set, which then glide.
    private func notch(_ e: NSEvent) {
        let t = target(cell(e)), lines = model.isShared == false ? model.wheelLines : 1
        if e.scrollingDeltaY != 0 { wheel(e.scrollingDeltaY > 0 ? "up" : "down", lines * max(1, Int(abs(e.scrollingDeltaY).rounded())), t.grid, e) }
        if e.scrollingDeltaX != 0 { wheel(e.scrollingDeltaX > 0 ? "left" : "right", lines, t.grid, e) }
    }

    // MARK: Files

    private func files(_ s: any NSDraggingInfo) -> [String] {
        (s.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL])?.map(\.path) ?? []
    }
    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation { files(sender).isEmpty ? [] : .copy }
    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let paths = files(sender)
        guard !paths.isEmpty else { return false }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(self)
        if onFileDrop(paths) { return true }
        model.run("open", .list(paths.map { .text($0) }))
        return true
    }
}

extension EditorView: @preconcurrency NSTextInputClient {
    func insertText(_ string: Any, replacementRange: NSRange) {
        let s = (string as? NSAttributedString)?.string ?? string as? String ?? ""
        marked = ""
        showMarked()
        guard !s.isEmpty else { return }
        // From the list of emoji, or dictated: no key was pressed for it.
        if isTyping { model.input(NvimKeys.text(s)) } else { model.paste(s) }
    }
    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        marked = (string as? NSAttributedString)?.string ?? string as? String ?? ""
        showMarked()
    }
    func unmarkText() { marked = ""; showMarked() }
    func selectedRange() -> NSRange { NSRange(location: 0, length: 0) }
    func markedRange() -> NSRange { marked.isEmpty ? NSRange(location: NSNotFound, length: 0) : NSRange(location: 0, length: marked.utf16.count) }
    func hasMarkedText() -> Bool { !marked.isEmpty }
    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }
    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        window?.convertToScreen(convert(cursorFrame, to: nil)) ?? .zero
    }
    func characterIndex(for point: NSPoint) -> Int { NSNotFound }
    /// Keys that are no text have gone their way before this is asked. Only one
    /// that ends what an input method had begun comes here, after its text.
    override func doCommand(by selector: Selector) {
        guard let event = ending, marked.isEmpty, let k = Self.key(event) else { return }
        ending = nil
        model.input(k)
    }
}
