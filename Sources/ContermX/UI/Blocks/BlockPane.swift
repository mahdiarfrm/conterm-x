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
        changes = model.$view.map { $0?.rows != nil }.combineLatest(model.$filter.map { $0 != nil }).removeDuplicates { $0 == $1 }
            .sink { [weak self] _ in
                DispatchQueue.main.async { DispatchQueue.main.async { if let self, self.holdsKeyboard { self.takeFocus() } } }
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
            if let self, e.window === self.window, let hit = self.window?.contentView?.hitTest(e.locationInWindow), hit.isDescendant(of: self) { onActivate() }
            return e
        }
    }

    private var hasFocus: Bool { (window?.firstResponder as? NSView)?.isDescendant(of: self) == true }
    /// Whether the keyboard was given to it, though what had it may be gone.
    private var wasGiven = false
    private var holdsKeyboard: Bool { hasFocus || wasGiven && window?.firstResponder === window }
    private func responderChanged() {
        guard wasGiven, let now = window?.firstResponder else { return }
        if now === window || now === content { takeFocus() } else if !hasFocus { wasGiven = false }
    }

    /// To the list itself: SwiftUI moves the focus only within what already
    /// has the keyboard, and a terminal beside this would go on typing.
    func takeFocus() {
        guard let window else { return }
        wasGiven = true
        guard model.filter == nil else {
            if window.firstResponder is NSText, hasFocus { return }
            if !hasFocus { window.makeFirstResponder(self) }
            return model.focus()
        }
        let list = Self.list(in: content) ?? self
        if window.firstResponder !== list { window.makeFirstResponder(list) }
    }
    private static func list(in view: NSView) -> NSTableView? {
        for v in view.subviews { if let t = v as? NSTableView ?? list(in: v) { return t } }
        return nil
    }

    override var acceptsFirstResponder: Bool { true }
    /// What the list has no use for ends here.
    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return super.keyDown(with: event) }
        switch event.keyCode {
        case 51: if let back = model.view?.back { model.call(back) }
        case 36, 76: if let row = model.selected { model.open(row) }
        default: super.keyDown(with: event)
        }
    }
}

/// Draws a `BlockView` with the system's own list, buttons and text.
struct BlockPane: View {
    @ObservedObject var model: BlockModel
    @ObservedObject var prefs: Preferences
    @State private var colors = Ghostty.App.shownColors()
    @State private var opacity = 1.0
    /// An action that waits for a yes.
    @State private var asked: BlockView.Action?
    @FocusState private var filtering: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isDark: Bool { NSColor(colors.ground).usingColorSpace(.sRGB).map { $0.luminance < 0.5 } ?? true }

    var body: some View {
        VStack(spacing: 0) {
            header
            if let problem = model.problem, model.view != nil { notice(problem) }
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.top, CGFloat(Glass.paneTop))
        .background(colors.ground.opacity(opacity))
        // It looks like the terminals beside it, whatever the window is.
        .environment(\.colorScheme, isDark ? .dark : .light)
        .onAppear { recolour(); model.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .contermConfigReloaded)) { _ in recolour() }
        .onChange(of: prefs.lightGlass) { recolour() }
        .onChange(of: model.focused) { filtering = model.filter != nil }
        .confirmationDialog(asked?.confirm ?? "", isPresented: .init(get: { asked != nil }, set: { if !$0 { asked = nil } }), presenting: asked) { a in
            Button(a.title, role: .destructive) { model.call(a.call) }
        }
    }

    private func recolour() {
        colors = Ghostty.App.shownColors()
        opacity = TerminalSheet.currentOpacity(of: colors)
    }

    // MARK: Parts

    private var header: some View {
        HStack(spacing: Theme.ui(8)) {
            if let back = model.view?.back {
                GlassButton(symbol: "chevron.left", help: "Back (⌫)", size: Glass.chip) { model.call(back) }.paneChip(in: Circle())
            }
            if model.filter != nil {
                TextField("Filter", text: .init(get: { model.filter ?? "" }, set: { model.filter = $0 }))
                    .textFieldStyle(.roundedBorder)
                    .focused($filtering)
                    .onSubmit { if let r = model.selected ?? model.rows.first { model.open(r) } }
                    .onExitCommand { model.filter = nil }
            } else {
                // The pill above has the title, unless pills are off.
                if !prefs.showPaneTitleBar, let title = model.view?.title { Text(title).fontWeight(.medium).lineLimit(1) }
                if let detail = model.view?.detail {
                    Text(detail).foregroundStyle(.secondary).lineLimit(1).contentTransition(.numericText())
                }
                Spacer(minLength: 0)
            }
            if let actions = model.view?.actions, !actions.isEmpty {
                GlassGroup {
                    HStack(spacing: Theme.ui(2)) {
                        ForEach(Array(actions.enumerated()), id: \.offset) { _, a in button(a) }
                    }
                    .padding(.horizontal, Theme.ui(3))
                    .paneChip()
                }
                .fixedSize()
            }
        }
        .font(.system(size: Theme.ui(12)))
        .frame(height: Glass.chip)
        .padding(.horizontal, Theme.ui(12)).padding(.bottom, Theme.ui(6))
        .animation(reduceMotion ? nil : Theme.Spring.snappy, value: model.view?.detail)
    }

    @ViewBuilder private func button(_ a: BlockView.Action) -> some View {
        if let symbol = BlockView.symbol(a.icon) {
            GlassButton(symbol: symbol, help: a.title, size: Glass.chip) { press(a) }
                .background(Circle().fill(Color.primary.opacity(a.on == true ? 0.14 : 0)).padding(2))
                .accessibilityAddTraits(a.on == true ? .isSelected : [])
        } else {
            Button(a.title) { press(a) }.buttonStyle(.plain).padding(.horizontal, Theme.ui(8))
        }
    }

    private func press(_ a: BlockView.Action) { if a.confirm == nil { model.call(a.call) } else { asked = a } }

    private func notice(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.triangle")
            .font(.system(size: Theme.ui(11))).foregroundStyle(Theme.warning)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.ui(14)).padding(.bottom, Theme.ui(6))
    }

    @ViewBuilder private var content: some View {
        if model.ended {
            quiet("This block has ended", "xmark.circle")
        } else if let v = model.view {
            if !v.known.isEmpty { BlockParts(model: model, parts: v.known, links: v.links != false, press: press) }
            else if v.rows != nil {
                if model.rows.isEmpty { quiet("Nothing matches", "magnifyingglass") } else { list }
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

    private var list: some View {
        List(model.rows, selection: $model.selection) { r in
            row(r).listRowSeparator(.hidden)
        }
        .listStyle(.inset)
        .scrollContentBackground(.hidden)
        .contextMenu(forSelectionType: String.self) { ids in
            if let r = one(ids) { menu(r) }
        } primaryAction: { ids in
            if let r = one(ids) { model.open(r) }
        }
    }

    private func one(_ ids: Set<String>) -> BlockView.Row? { ids.first.flatMap { id in model.rows.first { $0.id == id } } }

    @ViewBuilder private func row(_ r: BlockView.Row) -> some View {
        let line = HStack(spacing: Theme.ui(8)) {
            if let symbol = BlockView.symbol(r.icon) {
                Image(systemName: symbol).foregroundStyle(.secondary).frame(width: Theme.ui(18))
            }
            Text(r.title).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: Theme.ui(8))
            if let detail = r.detail { Text(detail).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).layoutPriority(-1) }
        }
        .font(.system(size: Theme.ui(12.5)))
        .accessibilityElement(children: .combine)
        // Onto a terminal, for its path; elsewhere, the file itself.
        if model.host == nil, let file = r.file { line.onDrag { NSItemProvider(object: URL(fileURLWithPath: file) as NSURL) } } else { line }
    }

    @ViewBuilder private func menu(_ r: BlockView.Row) -> some View {
        if r.call != nil { Button("Open") { model.open(r) } } else if r.pane != nil { Button("Go There") { model.open(r) } } else if r.file != nil {
            Button(model.host == nil ? "Open" : "Download") { model.open(r) }
        }
        if let file = r.file {
            if model.host == nil {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: file)]) }
            }
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(file, forType: .string)
            }
        }
        if let actions = r.actions, !actions.isEmpty {
            Divider()
            ForEach(Array(actions.enumerated()), id: \.offset) { _, a in Button(a.title) { press(a) } }
        }
    }
}

private extension TerminalColors {
    var ground: Color {
        Color(.sRGB, red: Double(background >> 16 & 0xff) / 255, green: Double(background >> 8 & 0xff) / 255, blue: Double(background & 0xff) / 255)
    }
}
private extension NSColor {
    var luminance: CGFloat { 0.2126 * redComponent + 0.7152 * greenComponent + 0.0722 * blueComponent }
}
