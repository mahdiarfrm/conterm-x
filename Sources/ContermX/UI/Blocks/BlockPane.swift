import AppKit
import Combine
import CxCore
import SwiftUI

/// A block's content in a pane, where a terminal has its surface.
final class BlockHost: NSView {
    let model: BlockModel
    private let content: NSHostingView<BlockPane>
    private let onActivate: () -> Void
    private var clicks: Any?
    private var changes: AnyCancellable?
    private var responder: NSKeyValueObservation?

    init(model: BlockModel, prefs: Preferences, onActivate: @escaping () -> Void) {
        self.model = model
        self.onActivate = onActivate
        content = NSHostingView(rootView: BlockPane(model: model, prefs: prefs))
        // As with the chrome over it, the title bar must not push it down.
        content.safeAreaRegions = []
        // The pane decides its size, not the longest row.
        content.sizingOptions = []
        super.init(frame: .zero)
        addSubview(content)
        // The list with the keyboard may be gone with the next view, and one
        // may come where there was none.
        changes = model.$view.map { ($0?.rows != nil ? 1 : 0) + ($0?.field != nil ? 2 : 0) }.combineLatest(model.$filter.combineLatest(model.$going) { $0 != nil || $1 != nil }).removeDuplicates { $0 == $1 }
            .sink { [weak self] _ in
                DispatchQueue.main.async { DispatchQueue.main.async { if let self, self.holdsKeyboard { self.takeFocus() } } }
            }
        model.onPage = { [weak self] in DispatchQueue.main.async { self.map { w in w.window?.makeFirstResponder(w.model.browsed?.view ?? w) } } }
        model.onTurn = { [weak self] toList in
            guard let self, window != nil else { return }
            isInList = toList && !model.rows.isEmpty
            // What is asked has yet to come, or to go.
            DispatchQueue.main.async { if self.holdsKeyboard { self.takeFocus() } }
        }
    }
    required init?(coder: NSCoder) { nil }

    override func layout() { super.layout(); content.frame = bounds }

    /// Rows and buttons take the clicks, so they are seen on their way there.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let clicks { NSEvent.removeMonitor(clicks) }
        clicks = nil
        responder = nil
        guard let window else { return }
        // SwiftUI drops the keyboard when it takes away a field that had it.
        responder = window.observe(\.firstResponder) { [weak self] _, _ in
            DispatchQueue.main.async { self?.responderChanged() }
        }
        clicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] e in
            if let self, e.window === self.window, let hit = self.window?.contentView?.hitTest(e.locationInWindow), hit.isDescendant(of: self) {
                if hit is NSTableView || hit.enclosingScrollView?.documentView is NSTableView { model.reader.leave() }
                onActivate()
            }
            return e
        }
    }

    private var hasFocus: Bool { (window?.firstResponder as? NSView)?.isDescendant(of: self) == true }
    /// Whether the keyboard was given to it, though what had it may be gone.
    private var wasGiven = false
    private var holdsKeyboard: Bool { hasFocus || wasGiven && window?.firstResponder === window }
    private func responderChanged() {
        guard let now = window?.firstResponder else { return }
        if hasFocus { if now is BlockTable.Table { isInList = true } else if (now as? WritingField.Field)?.isEntry == true { isInList = false } }
        guard wasGiven else { return }
        if now === window || now === content { takeFocus() } else if !hasFocus { wasGiven = false }
    }

    /// Whether one was in the list last, of a block that has a field below it:
    /// it is there to be written in, so that has the keyboard at first.
    private var isInList = false

    /// To the list itself: SwiftUI moves the focus only within what already
    /// has the keyboard, and a terminal beside this would go on typing.
    func takeFocus() {
        guard let window else { return }
        wasGiven = true
        // A name is being typed.
        guard model.asking == nil || model.asksBelow || !hasFocus else { return }
        guard model.filter == nil && model.going == nil else {
            if window.firstResponder is NSText, hasFocus { return }
            if !hasFocus { window.makeFirstResponder(self) }
            return model.focus()
        }
        if model.asksBelow, !isInList || model.asking != nil, let entry = Self.find(WritingField.Field.self, in: content, where: \.isEntry) {
            if window.firstResponder !== entry { window.makeFirstResponder(entry); entry.toEnd() }
            return
        }
        if model.browsed?.question != nil, let keys = Self.find(PageQuestion.Keys.Catcher.self, in: content) {
            let to = keys.wantsText ? Self.find(NSTextField.self, in: content, where: \.isEditable) ?? keys : keys
            if !hasFocus || window.firstResponder === self { window.makeFirstResponder(to) }
            return
        }
        let pointing = model.browsed.flatMap { $0.pointer.isOn ? $0.pointer.keys : nil }
        if let pointing, !(window.firstResponder is NSText) { window.makeFirstResponder(pointing); return }
        let list = model.browsed?.view ?? Self.list(in: content) ?? self
        // Within the page something else may have it.
        if model.browsed != nil, hasFocus, !(window.firstResponder is NSText), window.firstResponder !== self, window.firstResponder !== content { return }
        if window.firstResponder !== list { window.makeFirstResponder(list) }
    }
    private static func list(in view: NSView) -> NSTableView? { find(NSTableView.self, in: view) }
    private static func find<V: NSView>(_ kind: V.Type, in view: NSView, where isIt: (V) -> Bool = { _ in true }) -> V? {
        for v in view.subviews { if let t = (v as? V).flatMap({ isIt($0) ? $0 : nil }) ?? find(kind, in: v, where: isIt) { return t } }
        return nil
    }
    private func toEntry() { isInList = false; takeFocus() }

    // MARK: Keys

    override var acceptsFirstResponder: Bool { true }
    override func keyDown(with event: NSEvent) { if !press(event) { super.keyDown(with: event) } }
    /// Whether keys are meant for it, and not for a text field in it.
    var hasKeys: Bool { holdsKeyboard && !(window?.firstResponder is NSText) }

    /// The keys of the block's own actions, and those that every list has.
    func press(_ e: NSEvent) -> Bool {
        let keys = LuaActions.chords(e)
        if let page = model.browsed {
            func has(_ name: String) -> Bool { keys.contains(KeyChord(.cmd, name)) }
            if has("l") { model.going = page.address }
            else if has("r") { page.reload() }
            else if has("[") { model.pageBack() }
            else if has("]") { page.forward() }
            else if keys.contains(KeyChord([.cmd, .shift], "c")), page.pointer.canPoint { model.point() }
            else if keys.contains(KeyChord([.cmd, .opt], "i")) { page.showTools() }
            else if keys.contains(KeyChord([.cmd, .opt], "r")) { page.reloadAnew() }
            else if let (action, row) = model.action(for: keys) { model.perform(action, on: row) }
            else { return false }
            return true
        }
        if let (action, row) = model.action(for: keys) { model.perform(action, on: row); return true }
        func has(_ m: KeyChord.Modifiers, _ names: String...) -> Bool { names.contains { keys.contains(KeyChord(m, $0)) } }
        let reader = model.reader
        if reader.isInside {
            if has([], "up", "k") { reader.move(by: -1) }
            else if has([], "down", "j") { reader.move(by: 1) }
            else if has([], "n") || has(.opt, "down") { if !model.toChange(forward: true) { NSSound.beep() } }
            else if has([], "p") || has(.opt, "up") { if !model.toChange(forward: false) { NSSound.beep() } }
            else if has([], "space", "pagedown") { reader.move(by: 20) }
            else if has(.shift, "space") || has([], "pageup") { reader.move(by: -20) }
            else if has([], "enter") { reader.at.map(reader.begin) }
            else if has([], "left", "esc", "backspace") { reader.leave() }
            else if has(.cmd, "c"), let i = reader.at { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(reader.changes.lines[i].text, forType: .string) }
            else { return has([], "right") }
            return true
        }
        if model.fills, has([], "esc", "space", "left", "backspace") || has(.cmd, "up") { model.shrink() }
        else if has([], "enter", "right"), model.showsChanges { reader.enter() }
        else if model.asksBelow, model.selection.isEmpty && has([], "enter", "esc") || has([], "down") && model.selected?.id == model.rows.last?.id { toEntry() }
        else if has([], "enter") || has(.cmd, "down") { model.selected.map(model.press) }
        else if has([], "backspace") || has(.cmd, "up") || has([], "left") { model.view?.back.map({ model.call($0) }) }
        else if has([], "right") {
            // Into a folder, and never out of the list.
            guard let row = model.selected, row.call != nil else { return true }
            model.open(row)
        } else if has([.cmd, .shift], "g") {
            guard let place = model.view?.place, place.call != nil else { return false }
            model.filter = nil
            model.going = place.typed ?? ""
        }
        else if has([], "space"), model.closer != nil || model.selected?.view == true { model.looksCloser.toggle() }
        else if has([], "esc"), !model.selection.isEmpty { model.selection = [] }
        else if has(.cmd, "a") { Self.list(in: content)?.selectAll(nil) }
        else if has(.cmd, "c") {
            let rows = model.selectedRows.compactMap { r in r.item.map { (path: $0, isFolder: r.file == nil) } }
            guard !rows.isEmpty else { return false }
            Cargo.copy(rows, on: model.host)
        } else if has(.cmd, "v") {
            guard let drop = model.view?.drop, let cargo = Cargo.read(.general) else { return false }
            model.take(cargo, into: drop, moving: false)
        } else { return false }
        return true
    }
}

/// Draws a `BlockView` with the system's own list, buttons and text.
struct BlockPane: View {
    @ObservedObject var model: BlockModel
    @ObservedObject var prefs: Preferences
    @State private var colors = Ghostty.App.shownColors()
    @State private var opacity = 1.0
    @FocusState private var filtering: Bool
    /// For what an action asks where there is no list to type it in.
    @State private var typed = ""
    /// The place that is typed.
    @State private var there = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isDark: Bool { (tint ?? NSColor(colors.ground)).usingColorSpace(.sRGB).map { $0.luminance < 0.5 } ?? true }
    /// A page goes on above itself, in the bar.
    private var tint: NSColor? { model.browsed == nil ? nil : model.ground }

    var body: some View {
        VStack(spacing: 0) {
            // What comes below the address lies over the page.
            if hasHeader { header.zIndex(1) }
            if let problem = model.problem, model.view != nil { notice(problem) }
            if let news = model.news { notice(news, isGood: true) }
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            if let field = model.view?.field, !model.ended { BlockEntry(model: model, field: field) }
        }
        .padding(.top, CGFloat(Glass.paneTop))
        .background(tint.map { Color(nsColor: $0) } ?? colors.ground.opacity(opacity))
        .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: tint)
        // It looks like the terminals beside it, whatever the window is.
        .environment(\.colorScheme, isDark ? .dark : .light)
        .onAppear { recolour(); model.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .contermConfigReloaded)) { _ in recolour() }
        .onChange(of: prefs.lightGlass) { recolour() }
        .onChange(of: model.focused) { filtering = model.filter != nil || model.going != nil }
        .onChange(of: model.going) { _, place in if let place { there = place; filtering = true } }
        .confirmationDialog(model.confirming?.action.confirm ?? "", isPresented: .init(get: { model.confirming != nil }, set: { if !$0 { model.confirming = nil } }),
                            presenting: model.confirming) { a in
            Button(a.action.title, role: .destructive) { model.go(on: a) }
        }
        // In a list the name is typed where it will be.
        .alert(model.asking?.action.title ?? "", isPresented: .init(get: { model.asking != nil && !hasList && !model.asksBelow }, set: { if !$0 { model.asking = nil } })) {
            TextField("", text: $typed)
            Button("OK") { model.answer(typed) }
            Button("Cancel", role: .cancel) { model.asking = nil }
        }
        .onChange(of: model.asking) { _, a in typed = a.flatMap { a in a.action.into.flatMap { a.action.call.args?[$0]?.text } } ?? "" }
    }

    private func recolour() {
        colors = Ghostty.App.shownColors()
        opacity = TerminalSheet.currentOpacity(of: colors)
        // Not from what is around it: the bar takes the page's colour, and the page
        // would take after the bar.
        model.isDark = NSColor(colors.ground).usingColorSpace(.sRGB).map { $0.luminance < 0.5 } ?? true
    }

    /// Whether there is a table, which there is for a new row too.
    private var hasList: Bool {
        guard let v = model.view, v.known.isEmpty, v.text == nil, !model.ended else { return false }
        return v.rows != nil || v.drop != nil
    }

    // MARK: Parts

    /// Where there is nothing to say and nothing to do, no line is kept free for it.
    private var hasHeader: Bool {
        guard let v = model.view, model.browsed == nil, model.going == nil, model.filter == nil, v.known.isEmpty == false else { return true }
        return v.place?.trail.isEmpty == false || v.back != nil || v.detail != nil || v.actions?.isEmpty == false || model.arriving > 0 || !prefs.showPaneTitleBar
    }
    private var header: some View {
        Group {
            if let page = model.browsed {
                BrowserBar(model: model, page: page, pointer: page.pointer)
            } else if model.going != nil || model.filter != nil {
                HStack(spacing: Theme.ui(8)) { back; field }
            } else if let place = model.view?.place, !place.trail.isEmpty {
                // What there is no room for goes in this order: how much there
                // is in it, the beginning of the way, the one row for all.
                ViewThatFits(in: .horizontal) {
                    line { trail(place, 0); detail }
                    ForEach(0..<place.trail.count, id: \.self) { n in line { trail(place, n) } }
                    VStack(alignment: .leading, spacing: Theme.ui(4)) {
                        HStack(spacing: Theme.ui(8)) {
                            back
                            ViewThatFits(in: .horizontal) { ForEach(0..<place.trail.count, id: \.self) { trail(place, $0) } }
                            Spacer(minLength: 0)
                        }
                        .frame(height: Glass.chip)
                        tools
                    }
                }
            } else {
                line {
                    // The pill above has the title, unless pills are off.
                    if !prefs.showPaneTitleBar, let title = model.view?.title { Text(title).fontWeight(.medium).lineLimit(1) }
                    detail
                }
            }
        }
        .font(.system(size: Theme.ui(12)))
        .frame(minHeight: Glass.chip)
        .padding(.horizontal, Theme.ui(12)).padding(.bottom, Theme.ui(6))
        .animation(reduceMotion ? nil : Theme.Spring.snappy, value: model.view?.detail)
        .animation(reduceMotion ? nil : Theme.Spring.snappy, value: model.view?.actions?.count)
    }

    private func line(@ViewBuilder _ words: () -> some View) -> some View {
        HStack(spacing: Theme.ui(8)) { back; words(); Spacer(minLength: 0); tools }
    }

    private func trail(_ place: BlockView.Place, _ hidden: Int) -> some View {
        // Before the spacer, which would take half of the room from the last step.
        PlaceTrail(place: place, hidden: hidden, call: { model.call($0) }) { model.going = place.typed ?? "" }.layoutPriority(1)
    }

    @ViewBuilder private var back: some View {
        if let back = model.view?.back {
            GlassButton(symbol: "chevron.left", help: "Back (⌫)", size: Glass.chip) { model.call(back) }.paneChip(in: Circle())
        }
    }

    @ViewBuilder private var detail: some View {
        if let detail = model.arriving > 0 ? "Copying \(model.arriving == 1 ? "1 item" : "\(model.arriving) items")" : model.view?.detail {
            Text(detail).foregroundStyle(.secondary).lineLimit(1).contentTransition(.numericText())
        }
    }

    /// Where a place is typed, or what the list is narrowed to.
    @ViewBuilder private var field: some View {
        if model.going != nil {
            TextField("Where to go", text: $there)
                .textFieldStyle(.roundedBorder)
                .focused($filtering)
                .onSubmit { model.go(toTyped: there) }
                .onExitCommand { model.going = nil }
        } else {
            TextField("Filter", text: .init(get: { model.filter ?? "" }, set: { model.filter = $0 }))
                .textFieldStyle(.roundedBorder)
                .focused($filtering)
                .onSubmit { if let r = model.selected ?? model.rows.first { model.press(r) } }
                .onExitCommand { model.filter = nil }
        }
    }

    @ViewBuilder private var tools: some View {
        let actions = model.view?.actions ?? [], canLook = model.view?.rows?.contains { $0.view == true } == true
        if !actions.isEmpty || canLook {
            GlassGroup {
                HStack(spacing: Theme.ui(2)) {
                    ForEach(actions.numbered, id: \.id) { button($0.action) }
                    if canLook {
                        GlassButton(symbol: "sidebar.right", help: "Preview (space)", size: Glass.chip) { model.looksCloser.toggle() }
                            .background(Circle().fill(Color.primary.opacity(model.looksCloser ? 0.14 : 0)).padding(2))
                            .accessibilityAddTraits(model.looksCloser ? .isSelected : [])
                    }
                }
                .padding(.horizontal, Theme.ui(3))
                .paneChip()
            }
            .fixedSize()
        }
    }

    private func button(_ a: BlockView.Action) -> some View { BlockActionButton(action: a) { model.perform(a) } }

    private func notice(_ text: String, isGood: Bool = false) -> some View {
        Label(text, systemImage: isGood ? "checkmark" : "exclamationmark.triangle")
            .font(.system(size: Theme.ui(11))).foregroundStyle(isGood ? AnyShapeStyle(.secondary) : AnyShapeStyle(Theme.warning))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.ui(14)).padding(.bottom, Theme.ui(6))
    }

    @ViewBuilder private var content: some View {
        if model.ended {
            quiet("This block has ended", "xmark.circle")
        } else if let v = model.view {
            if !v.known.isEmpty { BlockParts(model: model, parts: v.known, links: v.links != false) }
            else if hasList {
                BlockSides(model: model) {
                    // Under what there is to say of an empty one, for it can be dropped on.
                    ZStack {
                        BlockTable(model: model)
                        if model.rows.isEmpty, model.asking == nil {
                            quiet(v.rows == nil ? v.note ?? "Nothing to show" : "Nothing matches", v.rows == nil ? "tray" : "magnifyingglass").allowsHitTesting(false)
                        }
                    }
                }
            } else if let text = v.text {
                ScrollView {
                    Text(text).font(.system(size: Theme.ui(12), design: .monospaced)).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(Theme.ui(14))
                }
            } else { quiet(v.note ?? "Nothing to show", "tray") }
        } else if let problem = model.problem {
            quiet(problem, "exclamationmark.triangle")
        } else { Color.clear }
    }

    private func quiet(_ text: String, _ symbol: String) -> some View {
        VStack(spacing: Theme.ui(8)) {
            Image(systemName: symbol).font(.system(size: Theme.ui(20)))
            Text(text).font(.system(size: Theme.ui(12.5))).multilineTextAlignment(.center)
        }
        .foregroundStyle(.secondary)
        .padding(Theme.ui(20))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// An action among others, by its icon where it has one.
struct BlockActionButton: View {
    let action: BlockView.Action, perform: () -> Void
    var body: some View {
        if let symbol = BlockView.symbol(action.icon) {
            GlassButton(symbol: symbol, help: action.hint, size: Glass.chip, action: perform)
                .background(Circle().fill(Color.primary.opacity(action.on == true ? 0.14 : 0)).padding(2))
                .accessibilityAddTraits(action.on == true ? .isSelected : [])
        } else {
            Button(action.title, action: perform).buttonStyle(.plain).padding(.horizontal, Theme.ui(8))
        }
    }
}

extension [BlockView.Action] {
    /// By title, so that one that comes doesn't make others out of those after
    /// it; and where a block gives two the same, by which of them it is.
    var numbered: [(id: String, action: BlockView.Action)] {
        var seen: [String: Int] = [:]
        return map { a in seen[a.title, default: 0] += 1; return ("\(seen[a.title]!) \(a.title)", a) }
    }
}

extension BlockView.Action {
    /// What it does, and the key for it.
    var hint: String { title + (key.flatMap { try? KeyChord(parsing: $0) }.map { " (\($0.symbols))" } ?? "") }
}

private extension TerminalColors {
    var ground: Color {
        Color(.sRGB, red: Double(background >> 16 & 0xff) / 255, green: Double(background >> 8 & 0xff) / 255, blue: Double(background & 0xff) / 255)
    }
}
private extension NSColor {
    var luminance: CGFloat { 0.2126 * redComponent + 0.7152 * greenComponent + 0.0722 * blueComponent }
}
