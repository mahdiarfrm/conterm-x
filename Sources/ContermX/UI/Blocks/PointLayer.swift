import AppKit
import CxCore
import SwiftUI
import WebKit

/// Over a page: what is pointed at, what is said about it, and what was said
/// before.
struct PointLayer: View {
    @ObservedObject var model: BlockModel
    @ObservedObject var page: WebPage
    @ObservedObject var pointer: PagePointer
    @State private var open: String?
    @State private var card = CGSize.zero
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { g in
            let all = CGRect(origin: .zero, size: g.size), at = page.placed
            ZStack(alignment: .topLeading) {
                if pointer.isOn { PointCatcher(page: page, pointer: pointer, isFree: pointer.draft == nil).frame(width: g.size.width, height: g.size.height) }
                Group {
                    if let f = pointer.frame { outline(f.offsetBy(dx: at.minX, dy: at.minY), dashed: true) }
                    else if let d = pointer.draft { outline(d.at.offsetBy(dx: at.minX, dy: at.minY)) }
                    else if let a = pointer.aim {
                        let r = a.at.offsetBy(dx: at.minX, dy: at.minY)
                        outline(r)
                        name(a, by: r, in: all)
                    }
                }
                .allowsHitTesting(false)
                ForEach(Array(pointer.notes.enumerated()), id: \.element.id) { i, n in
                    if let r = pointer.places[n.id] { mark(i + 1, n, at: r.offsetBy(dx: at.minX, dy: at.minY), in: at.isEmpty ? all : at) }
                }
                if let d = pointer.draft { composer(d, by: d.at.offsetBy(dx: at.minX, dy: at.minY), in: all) }
            }
            .frame(width: g.size.width, height: g.size.height, alignment: .topLeading)
            .clipped()
        }
        .animation(reduceMotion ? nil : Theme.Spring.crisp, value: pointer.aim)
        .animation(reduceMotion ? nil : Theme.Spring.snappy, value: pointer.draft?.id)
        .animation(reduceMotion ? nil : Theme.Spring.snappy, value: pointer.notes.map(\.id))
        .animation(reduceMotion ? nil : Theme.Spring.snappy, value: pointer.isOn)
    }

    // MARK: What is pointed at

    /// White within black, to be seen on any page.
    private func outline(_ r: CGRect, dashed: Bool = false) -> some View {
        let r = r.insetBy(dx: -3, dy: -3), shape = RoundedRectangle(cornerRadius: min(6, r.height / 2), style: .continuous)
        return shape.fill(.white.opacity(0.1))
            .overlay(shape.stroke(.black.opacity(0.55), lineWidth: 3.5))
            .overlay(shape.stroke(.white, style: .init(lineWidth: 1.5, dash: dashed ? [5, 4] : [])))
            .frame(width: max(r.width, 1), height: max(r.height, 1)).offset(x: r.minX, y: r.minY)
            .accessibilityHidden(true)
    }
    private func name(_ a: PagePointer.Aim, by r: CGRect, in all: CGRect) -> some View {
        HStack(spacing: Theme.ui(7)) {
            Text(a.what).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
            Text(a.size).foregroundStyle(.secondary).monospacedDigit().fixedSize()
        }
        .font(.system(size: Theme.ui(11))).padding(.horizontal, Theme.ui(9)).frame(height: Theme.ui(22))
        .frame(maxWidth: Theme.ui(300), alignment: .leading).fixedSize()
        .glassBubble()
        .alignmentGuide(.leading) { d in -min(max(r.minX - 3, 6), max(all.maxX - d.width - 6, 6)) }
        .alignmentGuide(.top) { d in
            let above = r.minY - d.height - 8
            return -(above > 4 ? above : min(r.maxY + 8, all.maxY - d.height - 6))
        }
    }

    // MARK: Saying it

    private func composer(_ d: PagePointer.Draft, by r: CGRect, in all: CGRect) -> some View {
        let wide = min(Theme.ui(300), all.width - 16)
        let below = r.maxY + 10, above = r.minY - card.height - 10
        let y = below + card.height <= all.maxY - 8 ? below : above >= 8 ? above : max(8, all.maxY - card.height - 8)
        return VStack(alignment: .leading, spacing: Theme.ui(9)) {
            if d.note == nil {
                HStack(spacing: Theme.ui(6)) {
                    Text(d.said.isEmpty ? d.what : d.said).fontWeight(.medium).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: Theme.ui(6))
                    if let s = d.source { Text(s).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head).transition(.opacity) }
                }
                .font(.system(size: Theme.ui(11)))
            }
            WritingField(text: d.text, label: "What to say about it", size: 13, type: pointer.type, finish: finish, cancel: cancel)
                .overlay(alignment: .topLeading) {
                    if d.text.isEmpty { Text("What should change?").font(.system(size: Theme.ui(13))).foregroundStyle(.tertiary).allowsHitTesting(false).accessibilityHidden(true) }
                }
            if let p = d.problem { Text(p).font(.system(size: Theme.ui(11))).foregroundStyle(Theme.warning).fixedSize(horizontal: false, vertical: true) }
            HStack(spacing: Theme.ui(8)) {
                Text("⇧↩ for a new line").font(.system(size: Theme.ui(10.5))).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 0)
                DropButton(title: "Cancel", action: cancel)
                DropButton(title: d.note == nil ? "Add" : "Save", prominent: true, action: finish)
                    .disabled(d.isSending || d.note == nil && d.text.allSatisfy(\.isWhitespace))
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(Theme.ui(13)).frame(width: wide)
        .glassPanel(corner: Theme.ui(18))
        .overPage(corner: Theme.ui(18))
        .onGeometryChange(for: CGSize.self) { $0.size } action: { card = $0 }
        .offset(x: min(max(r.midX - wide / 2, 8), max(all.maxX - wide - 8, 8)), y: y)
        .transition(.scale(scale: 0.94).combined(with: .opacity))
        .id(d.id)
        .accessibilityElement(children: .contain).accessibilityLabel("Note about \(d.said.isEmpty ? d.what : d.said)")
    }
    private func finish() { pointer.finish { a, text in if let into = a.into { model.call(.init(a.call.method, a.call.filled(into, text))) } }; back() }
    private func cancel() { pointer.cancel(); back() }
    /// The keyboard goes on with what it was at.
    private func back() { if !pointer.isOn { model.toPage() } }

    // MARK: What was said

    private func mark(_ number: Int, _ n: BlockView.Note, at r: CGRect, in page: CGRect) -> some View {
        let side = Theme.ui(22)
        return Button { open = open == n.id ? nil : n.id } label: {
            Text("\(number)").font(.system(size: Theme.ui(11), weight: .semibold)).monospacedDigit().foregroundStyle(.black)
                .frame(width: side, height: side).background(.white, in: .circle)
                .overlay(Circle().stroke(.black.opacity(0.25), lineWidth: 0.5)).shadow(color: .black.opacity(0.35), radius: 3, y: 1)
        }
        .buttonStyle(.plain)
        .help(n.text)
        .accessibilityLabel("Note \(number): \(n.text)")
        .popover(isPresented: .init(get: { open == n.id }, set: { if !$0, open == n.id { open = nil } }), arrowEdge: .trailing) { said(n) }
        // Where a text begins: its part can be much wider than its words.
        .offset(x: min(max(r.minX - side * 0.6, page.minX + 2), page.maxX - side - 2), y: max(r.minY - side * 0.6, page.minY + 2))
        // One that was scrolled away takes its number with it.
        .opacity(r.maxY < 0 || r.minY > page.maxY ? 0 : 1)
        .transition(.scale.combined(with: .opacity))
    }
    private func said(_ n: BlockView.Note) -> some View {
        VStack(alignment: .leading, spacing: Theme.ui(6)) {
            Text(n.text).font(.system(size: Theme.ui(12.5))).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: Theme.ui(4)) {
                if let d = n.detail { Text(d).font(.system(size: Theme.ui(10.5))).foregroundStyle(.secondary).lineLimit(1) }
                Spacer(minLength: Theme.ui(12))
                ForEach((n.actions ?? []).numbered, id: \.id) { _, a in
                    GlassButton(symbol: BlockView.symbol(a.icon) ?? "ellipsis", help: a.title, size: Theme.ui(24)) {
                        open = nil
                        if a.into != nil { pointer.change(n, with: a) } else { model.perform(a) }
                    }
                }
            }
        }
        .padding(Theme.ui(12)).frame(width: Theme.ui(260), alignment: .leading)
    }
}

/// Below the page: what to do with what was said. While nothing was, how it is done.
struct PointTray: View {
    @ObservedObject var model: BlockModel
    @ObservedObject var page: WebPage
    @ObservedObject var pointer: PagePointer

    var body: some View {
        let words = (model.view?.actions ?? []).filter { $0.icon == nil }
        if pointer.draft == nil, page.popup == nil, pointer.isOn || !words.isEmpty {
            HStack(spacing: Theme.ui(10)) {
                if words.isEmpty {
                    Text("Click a part of the page, or draw around several").foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8).padding(.leading, Theme.ui(4))
                }
                ForEach(words.numbered, id: \.id) { _, a in DropButton(title: a.title, prominent: true) { model.perform(a); pointer.turn(false) }.help(a.hint) }
                if pointer.isOn { DropButton(title: "Done") { pointer.turn(false); model.toPage() }.help("esc") }
                else if let hidden = pointer.notes.first(where: { pointer.places[$0.id] == nil || !isInSight($0) }) {
                    DropButton(title: "Show") { pointer.reveal(hidden) }
                }
            }
            .font(.system(size: Theme.ui(12)))
            .padding(.horizontal, Theme.ui(9)).frame(height: Theme.ui(42))
            .glassBubble()
            .padding(.horizontal, Theme.ui(8))
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }
    private func isInSight(_ n: BlockView.Note) -> Bool { pointer.places[n.id].map { $0.maxY > 0 && $0.minY < page.placed.height } ?? false }
}

/// Takes the pointer and the keys while parts are pointed at, so that a click
/// says something about a button instead of pressing it.
private struct PointCatcher: NSViewRepresentable {
    let page: WebPage, pointer: PagePointer
    /// Nothing is being written.
    let isFree: Bool

    final class Catcher: NSView {
        var page: WebPage, pointer: PagePointer
        /// The keyboard comes back from what was written in.
        var isFree = true { didSet { if isFree, !oldValue { DispatchQueue.main.async { [weak self] in self?.takeKeys() } } } }
        /// Only from what is in the same pane: it was asked for there.
        private func takeKeys() {
            guard let window, let now = window.firstResponder, now !== self else { return }
            let isElsewhere = (now as? NSView).map { v in v !== window.contentView && block.map(v.isDescendant) != true && v.window != nil } ?? (now !== window)
            if !isElsewhere { window.makeFirstResponder(self) }
        }
        private var from: CGPoint?
        init(_ page: WebPage, _ pointer: PagePointer) {
            self.page = page; self.pointer = pointer
            super.init(frame: .zero)
            pointer.keys = self
            addTrackingArea(.init(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect, .cursorUpdate], owner: self))
            setAccessibilityLabel("Click a part of the page to say something about it")
        }
        required init?(coder: NSCoder) { nil }
        override var isFlipped: Bool { true }
        override var acceptsFirstResponder: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            takeKeys()
        }
        private var block: BlockHost? { var v: NSView? = self; while let n = v, !(n is BlockHost) { v = n.superview }; return v as? BlockHost }
        private func place(_ e: NSEvent) -> CGPoint {
            let p = convert(e.locationInWindow, from: nil), o = page.placed.origin
            return CGPoint(x: p.x - o.x, y: p.y - o.y)
        }
        private func isOn(_ p: CGPoint) -> Bool { CGRect(origin: .zero, size: page.placed.size).contains(p) }

        override func cursorUpdate(with e: NSEvent) { NSCursor.crosshair.set() }
        override func mouseMoved(with e: NSEvent) { let p = place(e); if isOn(p) { pointer.move(to: p) } else { pointer.away() } }
        override func mouseExited(with e: NSEvent) { pointer.away() }
        override func mouseDown(with e: NSEvent) {
            window?.makeFirstResponder(self)
            if pointer.draft != nil { return pointer.cancel() }
            from = place(e)
            pointer.move(to: place(e))
        }
        override func mouseDragged(with e: NSEvent) {
            guard let from else { return }
            let p = place(e), all = CGRect(origin: .zero, size: page.placed.size)
            let r = CGRect(x: min(from.x, p.x), y: min(from.y, p.y), width: abs(p.x - from.x), height: abs(p.y - from.y)).intersection(all)
            // A hand that clicks moves a little.
            if pointer.frame != nil || r.width > 6 || r.height > 6 { pointer.draw(r.isNull ? nil : r) }
        }
        override func mouseUp(with e: NSEvent) {
            guard from != nil else { return }
            from = nil
            if let f = pointer.frame, f.width > 8, f.height > 8 { pointer.pickFrame() } else { pointer.draw(nil); pointer.pick(at: place(e)) }
        }
        /// The page is there to be looked through.
        override func scrollWheel(with e: NSEvent) { page.view.scrollWheel(with: e); if pointer.draft == nil { pointer.move(to: place(e)) } }
        override func keyDown(with e: NSEvent) {
            switch e.keyCode {
            case 53: pointer.frame != nil ? pointer.draw(nil) : pointer.turn(false); if !pointer.isOn { window?.makeFirstResponder(page.view) }
            case 126: pointer.widen(by: 1)
            case 125: pointer.widen(by: -1)
            case 36, 76: pointer.pick()
            default: super.keyDown(with: e)
            }
        }
    }
    func makeNSView(context: Context) -> Catcher { Catcher(page, pointer) }
    func updateNSView(_ v: Catcher, context: Context) { v.page = page; v.pointer = pointer; v.isFree = isFree }
}
