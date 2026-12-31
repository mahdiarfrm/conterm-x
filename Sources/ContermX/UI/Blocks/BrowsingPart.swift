import AppKit
import CxCore
import SwiftUI
import WebKit

/// The page itself, for one screen or for several, and what stands over it: what it
/// asks, what it has opened, who is at it, and why there is none.
struct BrowsingPart: View {
    @ObservedObject var model: BlockModel
    @ObservedObject var page: WebPage
    let about: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if let sides = page.sides { SideBySide(page: page, sides: sides, about: about) } else {
                PageView(page: page, about: about)
                    .overlay { if page.screen != nil { ScreenEdges(model: model, page: page) } }
                    .overlay { PointLayer(model: model, page: page, pointer: page.pointer) }
            }
        }
        // What was there before is still in it.
        .opacity(page.failure == nil ? 1 : 0).allowsHitTesting(page.failure == nil)
        .overlay { if let failure = page.failure { failed(failure) } }
        .overlay { if let popup = page.popup { PopupCard(page: page, popup: popup).id(popup.id).transition(.scale(scale: 0.95).combined(with: .opacity)) } }
        .overlay {
            if let q = page.question {
                PageQuestion(question: q, asker: asker, hasKeyboard: hasKeyboard) { yes, text in
                    let back = hasKeyboard
                    page.answer(yes, text)
                    if back { model.toPage() }
                }
                .id(q.id).transition(.opacity)
            }
        }
        .overlay {
            GeometryReader { g in
                VStack(spacing: Theme.ui(8)) {
                    PointTray(model: model, page: page, pointer: page.pointer)
                    AtWork(page: page)
                }
                .padding(.horizontal, Theme.ui(8))
                // Over the page, and not over the tools that are docked below it.
                .padding(.bottom, Theme.ui(14) + (page.sides == nil && page.placed.height > 0 ? max(0, g.size.height - page.placed.maxY) : 0))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: page.question?.id)
        .animation(reduceMotion ? nil : Theme.Spring.snappy, value: page.popup?.id)
    }

    private var asker: String {
        page.address.hasPrefix("/") ? (page.address as NSString).lastPathComponent : URLComponents(string: page.address).flatMap { c in c.host.map { $0 + (c.port.map { ":\($0)" } ?? "") } } ?? "The page"
    }
    /// Whether the keyboard is in what shows the page.
    private var hasKeyboard: Bool {
        var v = page.view.window?.firstResponder as? NSView
        while let now = v, !(now is BlockHost) { v = now.superview }
        return v.map(page.view.isDescendant) ?? false
    }

    private func failed(_ why: String) -> some View {
        VStack(spacing: Theme.ui(10)) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: Theme.ui(20)))
            Text(why).font(.system(size: Theme.ui(12.5))).multilineTextAlignment(.center)
            Button("Try Again") { page.reload() }
        }
        .foregroundStyle(.secondary).padding(Theme.ui(20))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - One screen

/// The edges of a screen, which can be drawn to another size, and what size it has.
private struct ScreenEdges: View {
    @ObservedObject var model: BlockModel
    @ObservedObject var page: WebPage
    @State private var from: PageScreen?
    @State private var over: Edge.Set = []

    var body: some View {
        if let s = page.screen, page.placed.width > 40 {
            let f = page.placed, isWhole = s.height != nil
            ZStack(alignment: .topLeading) {
                if isWhole {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(.primary.opacity(0.16), lineWidth: 1)
                        .frame(width: f.width, height: f.height).offset(x: f.minX, y: f.minY).allowsHitTesting(false)
                }
                handle(.trailing, s).position(x: f.maxX + Theme.ui(9), y: isWhole ? f.midY : f.minY + f.height / 2)
                if isWhole { handle(.bottom, s).position(x: f.midX, y: f.maxY + Theme.ui(9)) }
                Text(s.size + (page.scale < 0.995 ? "  ·  \(Int((page.scale * 100).rounded())) %" : "")).font(.system(size: Theme.ui(10.5), weight: .medium)).monospacedDigit()
                    .contentTransition(.numericText()).foregroundStyle(from == nil ? .secondary : .primary).fixedSize()
                    .position(x: f.midX, y: isWhole ? f.minY - PageScreen.edge / 2 : f.maxY + 40)
                    .allowsHitTesting(false)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
    private func handle(_ edge: Edge.Set, _ s: PageScreen) -> some View {
        let isWide = edge == .bottom
        return Capsule().fill(.primary.opacity(over == edge || from != nil ? 0.55 : 0.28))
            .frame(width: Theme.ui(isWide ? 40 : 4), height: Theme.ui(isWide ? 4 : 40)).padding(Theme.ui(6)).contentShape(.rect)
            .onHover { inside in
                over = inside ? edge : []
                if inside { (isWide ? NSCursor.resizeUpDown : .resizeLeftRight).set() } else { NSCursor.arrow.set() }
            }
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                .onChanged { g in
                    let was = from ?? s
                    from = was
                    // It stays in the middle, so both of its sides move.
                    let by = isWide ? g.translation.height : g.translation.width * 2
                    let n = Int((Double(isWide ? was.height ?? 800 : was.width) + by / max(page.scale, 0.05)).rounded())
                    var now = was
                    if isWide { now.height = min(max(n, 200), 4000) } else { now.width = min(max(n, 200), 4000) }
                    page.resize(to: now)
                }
                .onEnded { _ in from = nil; model.lay(out: page.screen, page.look) })
            .help("Drag to try another size")
            .accessibilityLabel(isWide ? "Height of the screen" : "Width of the screen").accessibilityValue("\((isWide ? s.height : s.width) ?? 0)")
            .accessibilityAdjustableAction { d in
                let by = d == .increment ? 20 : -20
                var now = s
                if isWide { now.height = min(max((s.height ?? 800) + by, 200), 4000) } else { now.width = min(max(s.width + by, 200), 4000) }
                model.lay(out: now, page.look)
            }
    }
}

// MARK: - Several screens

/// The page on a phone, a tablet and a laptop, each as high as there is room for.
private struct SideBySide: View {
    @ObservedObject var page: WebPage
    let sides: PageSides, about: String

    var body: some View {
        GeometryReader { g in
            let all = (sides.others.map(\.screen) + [sides.main]).sorted { $0.width < $1.width }, room = g.size.height - Theme.ui(58)
            let zooms = Self.zooms(all, high: room, wide: g.size.width - Theme.ui(16) * 2 - Theme.ui(22) * CGFloat(all.count - 1))
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: Theme.ui(22)) {
                    ForEach(Array(all.enumerated()), id: \.element) { i, s in
                        let w = (Double(s.width) * zooms[i]).rounded(.up), h = (Double(s.height ?? 800) * zooms[i]).rounded(.up)
                        VStack(spacing: Theme.ui(8)) {
                            HStack(spacing: Theme.ui(6)) {
                                Image(systemName: s.symbol)
                                Text(s.name).fontWeight(.medium)
                                Text(s.size).foregroundStyle(.secondary).monospacedDigit()
                            }
                            .font(.system(size: Theme.ui(11))).lineLimit(1).fixedSize().frame(width: w, alignment: .leading)
                            Group {
                                if s == sides.main { PageView(page: page, about: about, screen: s) }
                                else if let o = sides.others.first(where: { $0.screen == s }) { SideView(side: o, zoom: zooms[i]) }
                            }
                            .frame(width: w, height: h)
                            .clipShape(.rect(cornerRadius: 12, style: .continuous))
                            .overlay { RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(.primary.opacity(0.16), lineWidth: 1).allowsHitTesting(false) }
                        }
                    }
                }
                .padding(.horizontal, Theme.ui(16)).padding(.top, Theme.ui(8))
                .frame(minWidth: g.size.width, minHeight: g.size.height, alignment: .top)
            }
            .scrollIndicators(.automatic)
        }
    }
    /// All of them in the pane if they are still to be read then, and else as high as it.
    private static func zooms(_ all: [PageScreen], high: CGFloat, wide: CGFloat) -> [Double] {
        let each = all.map { min(0.9, max(high, 120) / Double($0.height ?? 800)) }
        let total = zip(all, each).reduce(0) { $0 + Double($1.0.width) * $1.1 }
        let by = wide / max(total, 1)
        return each.map { max($0 * min(1, max(by, 0.62)), 0.12) }
    }
}
private struct SideView: NSViewRepresentable {
    let side: PageSides.Side, zoom: Double
    final class Holder: NSView { override func layout() { super.layout(); for v in subviews where v.frame != bounds { v.frame = bounds } } }
    func makeNSView(context: Context) -> Holder { let h = Holder(); h.addSubview(side.view); return h }
    func updateNSView(_ h: Holder, context: Context) {
        if side.view.superview !== h { h.addSubview(side.view) }
        if side.view.pageZoom != zoom { side.view.pageZoom = zoom }
        h.needsLayout = true
        side.view.setAccessibilityLabel("The page on a \(side.screen.name.lowercased())")
    }
}

// MARK: - A window of the page

private struct PopupCard: View {
    let page: WebPage
    @ObservedObject var popup: PagePopup
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        GeometryReader { g in
            // Who is at the page is said below it.
            let below = page.isInUse || page.isHeld ? Theme.ui(44) : 0
            let w = min(popup.size.width, g.size.width - 24), h = min(popup.size.height + Theme.ui(38), g.size.height - 24 - below)
            ZStack {
                Color.black.opacity(0.28)
                VStack(spacing: 0) {
                    HStack(spacing: Theme.ui(7)) {
                        if popup.isLoading { ProgressView().controlSize(.mini) } else { Image(systemName: popup.address.hasPrefix("https") ? "lock" : "globe").foregroundStyle(.secondary) }
                        Text(URLComponents(string: popup.address).flatMap { c in c.host.map { $0 + (c.port.map { ":\($0)" } ?? "") } } ?? "New Window").fontWeight(.medium).lineLimit(1).truncationMode(.head)
                        Spacer(minLength: 0)
                        GlassButton(symbol: "xmark", help: "Close", size: Glass.chip - 4) { page.closePopup() }
                    }
                    .font(.system(size: Theme.ui(11.5))).padding(.leading, Theme.ui(13)).padding(.trailing, Theme.ui(6)).frame(height: Theme.ui(38))
                    .help(popup.address)
                    PopupView(view: popup.view)
                }
                .frame(width: max(w, 200), height: max(h, 160))
                .background(.background)
                .clipShape(.rect(cornerRadius: 16, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(.primary.opacity(0.14), lineWidth: 1).allowsHitTesting(false) }
                .shadow(color: .black.opacity(0.4), radius: 26, y: 12)
                .padding(.bottom, below)
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("A window that the page has opened")
    }
}
private struct PopupView: NSViewRepresentable {
    let view: WKWebView
    func makeNSView(context: Context) -> WKWebView {
        // It was opened by a click, so what is typed is meant for it.
        DispatchQueue.main.async { if let w = view.window, (w.firstResponder as? NSView) is WKWebView { w.makeFirstResponder(view) } }
        return view
    }
    func updateNSView(_ v: WKWebView, context: Context) {}
}

// MARK: - Somebody else at it

/// Says that an agent uses the page, for as long as it does, and takes it from
/// there.
private struct AtWork: View {
    @ObservedObject var page: WebPage
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if page.isHeld || page.isInUse {
                HStack(spacing: Theme.ui(8)) {
                    if page.isHeld { Image(systemName: "hand.raised").foregroundStyle(.secondary) } else { DotMotion(.sphere, size: Theme.ui(16)) }
                    Text(page.isHeld ? "The agent has to wait" : "An agent is using this page").lineLimit(1)
                    DropButton(title: page.isHeld ? "Let It Go On" : "Take Over") { page.hold(!page.isHeld) }
                }
                .font(.system(size: Theme.ui(12))).padding(.leading, Theme.ui(12)).padding(.trailing, Theme.ui(7)).frame(height: Theme.ui(38))
                .glassBubble()
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(reduceMotion ? nil : Theme.Spring.snappy, value: page.isInUse)
        .animation(reduceMotion ? nil : Theme.Spring.snappy, value: page.isHeld)
    }
}
