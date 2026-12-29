import AppKit
import CxNvim

/// Neovim's screen in layers: every window is one, with a picture for each of
/// its rows, so that scrolling moves pictures and draws only the rows that are
/// new. Nothing runs while nothing moves.
final class EditorView: NSView {
    let model: EditorModel
    var onActivate: () -> Void = {}
    /// Its title or folder is another, or there is a picture for the first time.
    var onTitle: () -> Void = {}
    private var hasTitle = false
    /// Something went from the clipboard, or to it.
    var onClip: (_ pasted: Bool, _ text: String) -> Void = { _, _ in }
    /// Its size is known, once.
    var onSized: (() -> Void)?
    /// The terminals' own colours, where Neovim names none, and how solid their
    /// ground is.
    private(set) var look = Look()
    struct Look {
        var colors = NvimScreen.Colors(), opacity = 1.0
        /// Another one whenever the font or colours are.
        var number = 0
    }

    private(set) var painter: EditorPainter
    /// Points that ⌘+ and ⌘− have added.
    private var enlarged = 0.0
    let stage = CALayer()
    private let cursor = CALayer(), typed = CALayer()
    private(set) var grids: [Int: EditorGridLayer] = [:]
    /// By how high they float.
    private var shadows: [Int: CALayer] = [:]

    /// Around the cells, as around a terminal's.
    static let inset = NSEdgeInsets(top: CGFloat(Glass.paneTop), left: 8, bottom: 6, right: 8)

    // Of the panels, which are in files of their own.
    let panels = EditorPanels(), foot = EditorCellsView(), band = CALayer(), files = CALayer(), tabsModel = EditorTabs.Model()
    private(set) lazy var overlay = EditorPanelsHost(panels)
    var tabs: NSView?
    var tabRow = EditorTabRow.none, tabsHeight: CGFloat = 0
    var isAskingForTabs = false, asksAgain = false
    /// A key was pressed that opens the command line.
    var opensLine = false
    /// The message seen last where there is no row for it, and its end.
    var lastNote = 0, noteEnd: DispatchWorkItem?
    /// The messages in lines, and the long ones as text, each with what it was
    /// made of: another key is no reason to make them once more.
    var said = (stamp: -1, lines: [[NvimScreen.Cell]]())
    var printed: (stamp: Int, look: Int, text: NSAttributedString)?
    /// Before this another long text isn't made.
    var printsAgain = 0.0, isPrintingLater = false
    var lastMenu: (items: [NvimMenu.Item], sizes: (Int, Int, Int))?

    // Of the input, which is in a file of its own.
    var pull: Pull?
    var pressed: (button: EditorModel.Mouse, grid: Int)?
    var lastCell: (Int, Int)?
    var marked = ""
    var isTyping = false
    /// The key that an input method is asked about while it has marked text.
    var ending: NSEvent?
    /// The pulls so far, and the last that went on by itself.
    var pulls = 0, rolls = 0
    /// Files for another machine. False: they are here, and Neovim opens them.
    var onFileDrop: (Cargo) -> Bool = { _ in false }

    init(model: EditorModel) {
        self.model = model
        painter = EditorPainter(EditorFont(Self.choice(scale: 2, enlarged: 0)))
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        layer?.masksToBounds = true
        for l in [band, files, stage] { layer?.addSublayer(l) }
        for v in [foot, overlay] { addSubview(v) }
        panels.onChoice = { [weak self] in self?.model.input($0) }
        panels.onItem = { [weak self] in self?.model.tell("nvim_select_popupmenu_item", .integer($0), true, true, .map([:])) }
        panels.onClose = { [weak self] in self?.closeOutput() }
        model.onRoom = { [weak self] in self?.makeRoom() }
        stage.anchorPoint = .zero
        for l in [cursor, typed] { l.anchorPoint = .zero; l.isHidden = true; stage.addSublayer(l) }
        cursor.zPosition = 100_000
        typed.zPosition = 100_001
        registerForDraggedTypes([Cargo.type, .fileURL])
        model.onChange = { [weak self] in self?.changed($0) }
        model.onCopy = { [weak self] in self?.keepFromAway($0) }
        dress()
        for (name, object) in [(Notification.Name.contermConfigReloaded, nil), (NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, nil)] as [(Notification.Name, Any?)] {
            let center = name == .contermConfigReloaded ? NotificationCenter.default : NSWorkspace.shared.notificationCenter
            center.addObserver(self, selector: #selector(configChanged), name: name, object: object)
        }
    }
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Font and colours

    private static func choice(scale: CGFloat, enlarged: Double) -> EditorFont.Choice {
        let size = UserConfigStore.read(key: "font-size").flatMap(Double.init) ?? 13
        return .init(family: UserConfigStore.read(key: "font-family").flatMap { $0.isEmpty ? nil : $0 }, size: min(max(size + enlarged, 6), 72), scale: scale,
                     wider: UserConfigStore.read(key: "adjust-cell-width"), higher: UserConfigStore.read(key: "adjust-cell-height"),
                     features: UserConfigStore.read(key: "font-feature").map { [$0] } ?? [])
    }
    /// Takes the font and colours as they are set now.
    private func dress() {
        let font = Self.choice(scale: window?.backingScaleFactor ?? painter.font.choice.scale, enlarged: enlarged)
        if font != painter.font.choice { painter = EditorPainter(EditorFont(font)) }
        painter.styles = { [weak self] in EditorPainter.own($0) ?? self?.model.screen.style($0) ?? .init() }
        let c = Ghostty.App.shownColors()
        look = .init(colors: .init(foreground: Int(c.foreground), background: Int(c.background)), opacity: TerminalSheet.currentOpacity(of: c), number: look.number)
        tabsHeight = tabRow.height(painter)
        for g in grids.values { g.forget() }
        needsLayout = true
        recolour()
        show()
    }
    @objc private func configChanged() { dress() }
    /// Nil is the size that is set.
    func enlarge(by points: Double?) {
        enlarged = points.map { enlarged + $0 } ?? 0
        dress()
    }

    private func recolour() {
        let c = model.screen.colors
        painter.colors = .init(foreground: c.foreground ?? look.colors.foreground, background: c.background ?? look.colors.background, special: c.special)
        // One that sets no background shows the terminal's.
        layer?.backgroundColor = painter.color(painter.background).copy(alpha: look.opacity)
        look.number += 1
        drawTabs()
    }

    // MARK: Size

    override func layout() {
        super.layout()
        still { stage.frame = bounds; overlay.frame = bounds }
        guard bounds.width > 40, bounds.height > 40 else { return }
        let c = painter.font.cellSize, i = Self.inset
        model.resize(columns: Int((bounds.width - i.left - i.right) / c.width), rows: Int((bounds.height - top - strip) / c.height), pixels: pixels)
        if let f = onSized { onSized = nil; f() }
        show()
        drawTabs()
        arrange()
    }
    /// The windows have more room, or less.
    private func makeRoom() {
        if case .none = tabRow, model.isShared == false { tabRow = model.tabsAtFirst }
        if model.isShared != false { tabRow = .none }
        tabsHeight = tabRow.height(painter)
        needsLayout = true
        layoutSubtreeIfNeeded()
    }
    var pixels: (UInt16, UInt16) {
        let s = painter.font.choice.scale
        return (UInt16(clamping: Int(bounds.width * s)), UInt16(clamping: Int(bounds.height * s)))
    }
    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        if let s = window?.backingScaleFactor, s != painter.font.choice.scale { dress() }
    }

    // MARK: What is shown

    private var isBehind = false
    /// Whether it is in sight. What changes meanwhile is drawn once it is.
    private(set) var isVisible = true
    func setVisible(_ on: Bool) {
        guard isVisible != on else { return }
        isVisible = on
        if on { if isBehind { show(); settle(); arrange() }; blink() } else { letGoOfPull(); stop(); settle(); cursor.removeAnimation(forKey: "blink") }
    }

    /// What it shows, also while it is out of sight.
    func picture(scale: CGFloat) -> CGImage? {
        guard model.isShown, let layer, bounds.width > 1, bounds.height > 1,
              let g = CGContext(data: nil, width: Int(bounds.width * scale), height: Int(bounds.height * scale), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        if isBehind {
            isVisible = true
            show(); settle()
            isVisible = false; isBehind = true
        }
        // A context counts from the bottom, and takes layers in the order they
        // were added.
        g.scaleBy(x: scale, y: -scale)
        g.translateBy(x: 0, y: -bounds.height)
        still { stage.sublayers?.sort { $0.zPosition < $1.zPosition } }
        layer.render(in: g)
        return g.makeImage()
    }

    /// What VoiceOver was told last.
    var told: (text: String, cursor: ScreenLines.Cell, selected: String)?, isTelling = false
    /// What is selected, for who has it read aloud.
    var selected = ""

    private func changed(_ c: NvimScreen.Changes) {
        if VoiceOver.shared.isOn { tellReaders() }
        if c.contains(.styles) { recolour() }
        if !c.isDisjoint(with: [.rows, .places, .styles, .cursor, .lines]) { show() }
        if !c.isDisjoint(with: [.tabs, .options]) { askForTabs() }
        if c.contains(.commandLine) { opensLine = false; moveCursor() }
        if !c.isDisjoint(with: [.commandLine, .menu, .notes, .styles]) || c.contains(.cursor) && panels.bar != nil { arrange() }
        if c.contains(.bell) { NSSound.beep() }
        if c.contains(.title) || !hasTitle { hasTitle = true; onTitle() }
    }
    func still(_ f: () -> Void) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        f()
        CATransaction.commit()
    }

    private var isCalm: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// Brings the layers in line with the screen.
    private func show() {
        guard isVisible else { isBehind = true; return }
        isBehind = false
        guard model.isShown else { return }
        still {
            let screen = model.screen, cell = painter.font.cellSize, scale = painter.font.choice.scale
            let all = [1] + screen.stack.filter { $0 != 1 }
            for (id, g) in grids where !all.contains(id) || screen.grids[id] == nil { g.layer.removeFromSuperlayer(); grids[id] = nil }
            // Windows let the ground through, so what is under them stays out.
            var windows: [(rows: Range<Int>, columns: Range<Int>)] = []
            for id in all where id != 1 { if let g = screen.grids[id], case .window(let r, let c) = g.place { windows.append((r..<r + g.rows.count, c..<c + g.columns)) } }
            var levels: [Int: (z: Int, path: CGMutablePath)] = [:]
            for (z, id) in all.enumerated() {
                guard let g = screen.grids[id] else { continue }
                let l = grids[id] ?? {
                    let new = EditorGridLayer(g)
                    new.layer.anchorPoint = .zero
                    grids[id] = new
                    stage.addSublayer(new.layer)
                    return new
                }()
                l.update(g, painter, scale: scale) { row in id == 1 ? windows.filter { $0.rows.contains(row) }.map(\.columns) : [] }
                let o = screen.origin(of: id)
                l.layer.position = CGPoint(x: Self.inset.left + CGFloat(o.column) * cell.width, y: top + CGFloat(o.row) * cell.height)
                l.layer.zPosition = CGFloat(z * 10)
                l.layer.backgroundColor = nil
                if id != 1, let whole = screen.grids[1] {
                    let f = l.layer.frame, i = Self.inset
                    // What floats over everything does so over the rows of the
                    // command line and of tabs too, as in a terminal.
                    let floats = if case .float = g.place { true } else { false }
                    l.reach(.init(top: o.row <= 0 && (floats || tabsHeight == 0) ? top : 0, left: o.column <= 0 ? i.left : 0,
                                  bottom: Int(o.row) + g.rows.count >= whole.rows.count && (floats || strip == i.bottom) ? bounds.height - f.maxY : 0,
                                  right: Int(o.column) + g.columns >= whole.columns ? bounds.width - f.maxX : 0), painter.ground(of: g))
                }
                switch g.place {
                case .messages(_, _, let isOver): if isOver { l.layer.backgroundColor = painter.color(painter.background) }
                case .float(_, _, _, _, let level, _):
                    // One that lets through what is behind it says so in its
                    // cells.
                    guard g.rows.first?.cells.first.map({ screen.style($0.style).blend }) ?? 0 == 0 else { continue }
                    l.layer.backgroundColor = painter.color(painter.background)
                    let f = l.layer.frame
                    if f.width < bounds.width * 0.98 || f.height < bounds.height * 0.9 {
                        if levels[level] == nil { levels[level] = (z, CGMutablePath()) }
                        levels[level]!.path.addRect(f)
                    }
                default: break
                }
            }
            for (level, l) in shadows where levels[level] == nil { l.removeFromSuperlayer(); shadows[level] = nil }
            for (level, (z, path)) in levels {
                let l = shadows[level] ?? CALayer()
                if shadows[level] == nil { shadows[level] = l; stage.addSublayer(l) }
                l.shadowColor = .black; l.shadowOpacity = 0.35; l.shadowRadius = 14; l.shadowOffset = CGSize(width: 0, height: 6)
                l.shadowPath = path
                l.zPosition = CGFloat(z * 10 - 5)
            }
            moveCursor()
        }
        if isCalm || window == nil { settle() } else if moves { run() }
    }

    // MARK: Cursor

    private(set) var hasFocus = false
    /// Across the view, and down from the top of all that its grid has scrolled:
    /// so it stays with its line while that moves.
    private var across = EditorSpring(0), down = EditorSpring(0)
    private var cursorGrid = 0
    private var drawnCursor: EditorCursor?

    /// The size of the cursor's cell or two, and what is in them.
    private var underCursor: [NvimScreen.Cell] {
        let c = model.screen.cursor
        guard let row = model.screen.grids[c.grid]?.rows, row.indices.contains(c.row), row[c.row].cells.indices.contains(c.column) else { return [.init()] }
        let cells = row[c.row].cells
        return cells.indices.contains(c.column + 1) && cells[c.column + 1].text.isEmpty ? [cells[c.column], cells[c.column + 1]] : [cells[c.column]]
    }

    private func moveCursor() {
        let screen = model.screen, at = screen.cursor
        guard let g = screen.grids[at.grid], let l = grids[at.grid], !screen.isBusy, screen.commandLines.isEmpty else { cursor.isHidden = true; return }
        let isNew = cursor.isHidden
        cursor.isHidden = false
        let o = screen.origin(of: at.grid)
        let isInBody = g.body.contains(at.row)
        let y = o.row + Double(at.row) + (isInBody ? Double(g.scrolled) : 0)
        if cursorGrid != at.grid {
            // From where it is seen now.
            down.value += (l.scroll.value) - (grids[cursorGrid]?.scroll.value ?? lastScroll)
            cursorGrid = at.grid
        }
        let was = (across.target, down.target)
        across.target = o.column + Double(at.column); down.target = y
        // What is typed follows the fingers without a delay.
        let isStep = screen.mode.name == "insert" && was.1 == y && abs(was.0 - across.target) <= 2
        if isNew || isStep { across.jump(); down.jump() }

        let now = EditorCursor(over: underCursor, screen, painter, hasFocus: hasFocus)
        if drawnCursor != now { now.draw(in: cursor, painter); drawnCursor = now }
        placeCursor()
        blink()
        typed.isHidden = marked.isEmpty || panels.bar != nil
    }
    /// Where its grid was when that has gone.
    private var lastScroll = 0.0

    /// Where it is seen, from the top left of the view.
    private func placeCursor() {
        guard let l = grids[cursorGrid], let g = model.screen.grids[cursorGrid] else { return }
        let cell = painter.font.cellSize, scale = painter.font.choice.scale, isInBody = g.body.contains(model.screen.cursor.row)
        lastScroll = l.scroll.value
        var row = down.value - (isInBody ? l.scroll.value : 0)
        if isInBody {
            // Its line may be out of sight for the moment.
            let top = model.screen.origin(of: cursorGrid).row + Double(g.body.lowerBound)
            if across.isSettled, down.isSettled { row = min(max(row, top), top + Double(g.body.count - 1)) }
        }
        var p = CGPoint(x: Self.inset.left + CGFloat(across.value) * cell.width, y: top + CGFloat(row) * cell.height)
        if drawnCursor?.hasFocus == true, drawnCursor?.shape.shape == .underline { p.y += cell.height - cursor.bounds.height }
        cursor.position = CGPoint(x: (p.x * scale).rounded() / scale, y: (p.y * scale).rounded() / scale)
        typed.position = CGPoint(x: cursor.position.x, y: (top + CGFloat(row) * cell.height).rounded())
    }
    /// The cell of the cursor, for the window of an input method.
    var cursorFrame: CGRect {
        barCursor ?? CGRect(origin: CGPoint(x: cursor.position.x, y: typed.position.y), size: painter.font.cellSize)
    }

    private func blink() { EditorCursor.blink(cursor, model.screen.shape, hasFocus && isVisible) }

    /// Text that an input method is still working on, where it will be.
    func showMarked() {
        still {
            typed.isHidden = marked.isEmpty || panels.bar != nil
            if panels.bar != nil { arrange() }
            guard !marked.isEmpty else { typed.contents = nil; return }
            var cells: [NvimScreen.Cell] = []
            for c in marked {
                cells.append(.init(String(c)))
                if c.unicodeScalars.first.map({ $0.properties.isEmojiPresentation || (0x1100...0x115F).contains($0.value) || (0x2E80...0xA4CF).contains($0.value) || (0xAC00...0xD7A3).contains($0.value) || (0xF900...0xFAFF).contains($0.value) || (0xFF00...0xFF60).contains($0.value) }) == true { cells.append(.init("")) }
            }
            var style = NvimStyle()
            style.line = .single
            let cell = painter.font.cellSize
            typed.contentsScale = painter.font.choice.scale
            typed.contents = painter.picture(cells, in: style)
            typed.backgroundColor = painter.color(painter.background)
            typed.bounds = CGRect(x: 0, y: 0, width: cell.width * CGFloat(cells.count), height: cell.height)
        }
    }

    // MARK: Movement

    private var link: CADisplayLink?
    private var last = 0.0
    /// How many times a second a movement closes most of its way.
    private static let pace = 26.0, cursorPace = 42.0

    private var moves: Bool { !across.isSettled || !down.isSettled || grids.values.contains { $0.finger != nil || !$0.scroll.isSettled } }
    func run() {
        guard link == nil, isVisible, window != nil else { return }
        let l = displayLink(target: self, selector: #selector(tick))
        l.add(to: .main, forMode: .common)
        link = l
        last = 0
    }
    private func stop() {
        link?.invalidate()
        link = nil
    }
    @objc private func tick(_ l: CADisplayLink) {
        // The first frame comes a frame after what started it.
        let frame = l.targetTimestamp - l.timestamp
        let dt = min(last == 0 ? frame : l.targetTimestamp - last, 0.05)
        last = l.targetTimestamp
        step(dt)
        if !moves { stop() }
    }
    /// All that moves, a moment further.
    func step(_ dt: Double) {
        let cell = painter.font.cellSize
        still {
            // A cursor whose line scrolls away under it moves as that does, or
            // it would leave its line and come back.
            let scrolls = grids[cursorGrid].map { !$0.scroll.isSettled && $0.finger == nil } == true
            for g in grids.values { _ = g.step(dt, Self.pace, cell) }
            across.step(dt, Self.cursorPace)
            down.step(dt, scrolls ? Self.pace : Self.cursorPace)
            placeCursor()
        }
    }
    /// Everything where it belongs, at once.
    func settle() {
        still {
            for g in grids.values where g.finger == nil { g.jump(painter.font.cellSize) }
            across.jump(); down.jump()
            placeCursor()
        }
    }

    // MARK: Focus

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        let center = NotificationCenter.default
        for n in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] { center.removeObserver(self, name: n, object: nil) }
        guard let window else { return stop() }
        for n in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] { center.addObserver(self, selector: #selector(focusChanged), name: n, object: window) }
        dress()
        focusChanged()
    }
    override func becomeFirstResponder() -> Bool {
        onActivate()
        DispatchQueue.main.async { [weak self] in self?.focusChanged() }
        return true
    }
    override func resignFirstResponder() -> Bool {
        DispatchQueue.main.async { [weak self] in self?.focusChanged() }
        return true
    }
    @objc private func focusChanged() {
        let on = window?.isKeyWindow == true && (window?.firstResponder === self || (window?.firstResponder as? NSView)?.isDescendant(of: self) == true)
        guard on != hasFocus else { return }
        hasFocus = on
        model.focus(on)
        if !on, !marked.isEmpty { inputContext?.discardMarkedText(); marked = ""; showMarked() }
        still { moveCursor() }
        if panels.bar != nil { arrange() }
    }
}
