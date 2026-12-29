import AppKit
import CxNvim
import SwiftUI

/// What Neovim leaves to its viewer to show, in panels of glass over the text:
/// the command line and its questions, what can be completed, and messages that
/// are longer than a line. Where each of them is, `EditorView` works out.
@MainActor
final class EditorPanels: ObservableObject {
    typealias Cell = NvimScreen.Cell

    /// An answer to a question, and the key that gives it.
    struct Choice: Equatable, Identifiable {
        var name: String, key: String, isUsual: Bool
        var id: String { key }
    }
    struct Bar: Equatable {
        var frame: CGRect
        var content: EditorCellsView.Content
        var choices: [Choice] = []
    }
    struct Menu: Equatable {
        var frame: CGRect, items: [NvimMenu.Item], chosen: Int?
        /// How wide the columns are, in cells; one that is empty is 0.
        var word: Int, kind: Int, more: Int
        var rowHeight: CGFloat
        /// What is known of the chosen one, beside the list.
        var info: String?, infoFrame = CGRect.zero
    }
    struct Output: Equatable {
        var frame: CGRect, text: NSAttributedString
        /// Of its last message: a longer one stays at its end.
        var number: Int
    }
    /// A message of one line, where there is no row for it.
    struct Note: Equatable { var frame: CGRect, content: EditorCellsView.Content }

    @Published private(set) var bar: Bar?
    @Published private(set) var menu: Menu?
    @Published private(set) var output: Output?
    @Published private(set) var note: Note?
    @Published private(set) var isDark = true
    @Published private(set) var ground = Color.black

    var painter: EditorPainter?
    var corner: CGFloat = 8
    let scroller = EditorOutputScroller()

    var onChoice: (String) -> Void = { _ in }
    var onItem: (Int) -> Void = { _ in }
    var onClose: () -> Void = {}

    /// One that comes or goes does so in a moment; what changes in it is there
    /// at once.
    private func set<T: Equatable>(_ path: ReferenceWritableKeyPath<EditorPanels, T?>, _ new: T?) {
        guard self[keyPath: path] != new else { return }
        if (self[keyPath: path] == nil) != (new == nil) { withAnimation(Theme.Spring.crisp) { self[keyPath: path] = new } } else { self[keyPath: path] = new }
    }
    func show(bar new: Bar?) { set(\.bar, new) }
    func show(menu new: Menu?) { set(\.menu, new) }
    func show(output new: Output?) { set(\.output, new) }
    func show(note new: Note?) { set(\.note, new) }
    func dress(_ p: EditorPainter, corner: CGFloat) {
        painter = p
        self.corner = corner
        let c = p.background, light = 0.299 * Double(c >> 16 & 255) + 0.587 * Double(c >> 8 & 255) + 0.114 * Double(c & 255)
        isDark = light < 140
        ground = Color(cgColor: p.color(c))
    }
    var frames: [CGRect] { [bar?.choices.isEmpty == false ? bar?.frame : nil, menu?.frame, output?.frame].compactMap { $0 } }

    /// The answers that a question names, as "[Y]es, (N)o, (C)ancel: " does, and
    /// what comes before them. None if there aren't two.
    static func choices(of prompt: String) -> (question: String, choices: [Choice]) {
        // As 0.10 asks before it replaces something.
        if let m = prompt.firstMatch(of: /\ *\(y\/n\/a\/q\/l[^)]*\)\?\s*$/) {
            return (prompt[..<m.range.lowerBound] + "?", ["Yes", "No", "All", "Quit", "Last"].map { .init(name: $0, key: $0.prefix(1).lowercased(), isUsual: false) })
        }
        var out: [Choice] = [], first: Substring.Index?
        for m in prompt.matches(of: /(\w*)([\[(])(\w)[\])](\w*)/) {
            let key = String(m.3)
            guard !out.contains(where: { $0.key == key.lowercased() }) else { continue }
            let word = String(m.1) + key + String(m.4)
            out.append(.init(name: word.prefix(1).uppercased() + word.dropFirst(), key: key.lowercased(), isUsual: m.2 == "["))
            if first == nil { first = m.range.lowerBound }
        }
        guard out.count > 1, let first else { return (prompt, []) }
        return (prompt[..<first].trimmingCharacters(in: .whitespaces), out)
    }
}

/// Lets the pointer through to the text wherever there is no panel.
final class EditorPanelsHost: NSHostingView<EditorPanelsView> {
    private let panels: EditorPanels
    init(_ p: EditorPanels) {
        panels = p
        super.init(rootView: EditorPanelsView(panels: p))
        sizingOptions = []
        safeAreaRegions = []
    }
    required init(rootView: EditorPanelsView) { panels = rootView.panels; super.init(rootView: rootView) }
    required init?(coder: NSCoder) { nil }
    override var acceptsFirstResponder: Bool { false }
    override func hitTest(_ point: NSPoint) -> NSView? {
        let p = convert(point, from: superview)
        return panels.frames.contains { $0.contains(p) } ? super.hitTest(point) : nil
    }
}

struct EditorPanelsView: View {
    @ObservedObject var panels: EditorPanels

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            if let o = panels.output {
                output(o).placed(o.frame, panels).transition(.panel(8))
            }
            if let n = panels.note {
                cells(n.content).placed(n.frame, panels).transition(.panel(8))
            }
            if let b = panels.bar {
                bar(b).placed(b.frame, panels, .bottomLeading).transition(.panel(6))
            }
            if let m = panels.menu {
                EditorMenuList(menu: m, painter: panels.painter, onItem: panels.onItem).placed(m.frame, panels).transition(.opacity)
                if let info = m.info {
                    ScrollView { Text(info).font(font).frame(maxWidth: .infinity, alignment: .leading).padding(10) }
                        .placed(m.infoFrame, panels).transition(.opacity)
                }
            }
        }
        .environment(\.colorScheme, panels.isDark ? .dark : .light)
    }

    private var font: Font { panels.painter.map { Font($0.font.plain) } ?? .body.monospaced() }

    private func cells(_ c: EditorCellsView.Content) -> some View {
        EditorCells(content: c, painter: panels.painter).padding(.horizontal, EditorView.padding.width).padding(.vertical, EditorView.padding.height)
            .accessibilityElement().accessibilityLabel(c.rows.map { $0.map(\.text).joined() }.joined(separator: "\n"))
    }

    private func bar(_ b: EditorPanels.Bar) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            cells(b.content)
            if !b.choices.isEmpty {
                HStack(spacing: 6) {
                    ForEach(b.choices) { c in
                        Button { panels.onChoice(c.key) } label: {
                            HStack(spacing: 6) {
                                Text(c.name)
                                Text(c.key.uppercased()).foregroundStyle(.secondary)
                            }
                            .font(.system(size: 12, weight: c.isUsual ? .semibold : .regular))
                            .padding(.horizontal, 10).frame(height: 24)
                            .glassFill(c.isUsual)
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(c.name)
                    }
                }
                .padding(.horizontal, EditorView.padding.width)
                .frame(height: EditorView.choiceHeight - EditorView.padding.height, alignment: .top)
            }
        }
    }

    private func output(_ o: EditorPanels.Output) -> some View {
        EditorOutputText(output: o, scroller: panels.scroller)
            .overlay(alignment: .topTrailing) {
                Button(action: panels.onClose) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                        .frame(width: 22, height: 22).glassFill(false).contentShape(Circle())
                }
                .buttonStyle(.plain).padding(6).help("Close (esc)").accessibilityLabel("Close")
            }
    }
}

private struct EditorCells: NSViewRepresentable {
    let content: EditorCellsView.Content, painter: EditorPainter?
    func makeNSView(context: Context) -> EditorCellsView { EditorCellsView() }
    func updateNSView(_ v: EditorCellsView, context: Context) { if let painter { v.show(content, painter) } }
}

private extension AnyTransition {
    static func panel(_ rise: CGFloat) -> AnyTransition { .opacity.combined(with: .offset(y: rise)) }
}

private extension View {
    /// In its place on glass, with enough of the editor's own ground in it that
    /// what lies behind never makes it hard to read.
    func placed(_ frame: CGRect, _ p: EditorPanels, _ side: Alignment = .topLeading) -> some View {
        let shape = RoundedRectangle(cornerRadius: p.corner, style: .continuous)
        return self.frame(width: frame.width, height: frame.height, alignment: side)
            .background(shape.fill(p.ground.opacity(0.8)))
            .overlay(shape.strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5).allowsHitTesting(false))
            .glassPanel(corner: p.corner)
            .offset(x: frame.minX, y: frame.minY)
    }
}

/// The words that can be chosen from. Only the rows in sight are there.
private struct EditorMenuList: View {
    let menu: EditorPanels.Menu, painter: EditorPainter?, onItem: (Int) -> Void

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(menu.items.indices, id: \.self) { i in
                        row(menu.items[i], i == menu.chosen).id(i)
                            .contentShape(Rectangle())
                            .onTapGesture { onItem(i) }
                    }
                }
                .padding(.vertical, 4)
            }
            .scrollIndicators(CGFloat(menu.items.count) * menu.rowHeight + 8 > menu.frame.height + 1 ? .automatic : .never)
            .onChange(of: menu.chosen, initial: true) { _, new in if let new { reader.scrollTo(new) } }
        }
        .accessibilityLabel("Completions")
    }

    private func row(_ i: NvimMenu.Item, _ isChosen: Bool) -> some View {
        HStack(spacing: 12) {
            column(i.word, menu.word)
            if menu.kind > 0 { column(i.kind, menu.kind).opacity(0.65) }
            if menu.more > 0 { column(i.menu, menu.more).opacity(0.5) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, EditorView.padding.width - 4)
        .frame(height: menu.rowHeight)
        .glassFill(isChosen, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
        .padding(.horizontal, 4)
        .accessibilityElement()
        .accessibilityLabel([i.word, i.kind, i.menu].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityAddTraits(isChosen ? [.isSelected, .isButton] : .isButton)
    }
    /// Drawn as the text of the editor is, whose letters the system would make
    /// heavier.
    @ViewBuilder private func column(_ s: String, _ cells: Int) -> some View {
        if let painter {
            let all = EditorText.cells(s), seen = all.count > cells ? Array(all.prefix(max(0, cells - 1))) + [.init("…")] : all, c = painter.font.cellSize
            Group { if let p = painter.picture(seen) { Image(decorative: p, scale: painter.font.choice.scale) } }
                .frame(width: CGFloat(cells) * c.width, height: c.height, alignment: .leading)
        }
    }
}
