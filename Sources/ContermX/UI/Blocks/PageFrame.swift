import AppKit
import Combine
import SwiftUI
import WebKit

/// Where a page is shown: as wide as the pane, or as another screen would have
/// it. The page belongs to the pane's model and is only lent to this.
final class PageFrame: NSView {
    let page: WebPage
    /// What is seen while the page is as long as all that is on it.
    private var still: NSImageView?
    private var stretched: CGFloat?
    private let ring = CAShapeLayer(), hand = CALayer()
    /// Around the page, for the developer tools: they dock beside a page in the view
    /// that has it, and move both there.
    private let holder = NSView()
    /// Another screen than the page has, where several are side by side.
    var screen: PageScreen? { didSet { if screen != oldValue { needsLayout = true } } }

    init(_ page: WebPage) {
        self.page = page
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        ring.fillColor = nil
        ring.lineWidth = 2
        // To be seen on a light page and on a dark one.
        ring.strokeColor = .white
        ring.shadowColor = .black
        ring.shadowOpacity = 0.9
        ring.shadowRadius = 2
        ring.shadowOffset = .zero
        ring.opacity = 0
        ring.zPosition = 10
        layer?.addSublayer(ring)
        // The pointer of an agent, which has none of its own.
        let arrow = NSCursor.arrow.image
        hand.contents = arrow
        hand.contentsScale = 2
        hand.bounds = CGRect(origin: .zero, size: arrow.size).applying(.init(scaleX: 1.25, y: 1.25))
        hand.anchorPoint = CGPoint(x: 0.25, y: 0.2)
        hand.shadowOpacity = 0.35; hand.shadowRadius = 3; hand.shadowOffset = .init(width: 0, height: 2)
        hand.opacity = 0
        hand.zPosition = 11
        layer?.addSublayer(hand)
        holder.wantsLayer = true
        holder.autoresizesSubviews = false
        addSubview(holder)
    }
    required init?(coder: NSCoder) { nil }

    static func of(_ v: WKWebView) -> PageFrame? { v.superview?.superview as? PageFrame }

    /// The last that came to a window has the page. One that fades out is still
    /// updated, and would take it back at every change.
    func take() {
        guard page.frame == nil || page.frame === self else { return }
        page.frame = self
        guard page.view.superview !== holder else { return }
        holder.addSubview(page.view)
        page.view.autoresizingMask = [.width, .height]
        // The tools move it when they are docked, and made larger or smaller.
        moves = NotificationCenter.default.publisher(for: NSView.frameDidChangeNotification, object: page.view).sink { [weak self] _ in self?.tell() }
        needsLayout = true
    }
    override var isFlipped: Bool { true }
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { page.frame = self; take() }
    }

    override func layout() {
        super.layout()
        guard page.view.superview === holder, bounds.width > 0, bounds.height > 0 else { return }
        let f: CGRect, zoom: Double
        if let s = screen ?? page.screen {
            // What is larger than the pane is made smaller, so that all of it is seen.
            let edge = s.height == nil || screen != nil ? 0 : PageScreen.edge
            let room = CGSize(width: bounds.width - edge * 2, height: bounds.height - edge * 2)
            zoom = s.zoom(in: room, page.zoom)
            let w = min((Double(s.width) * zoom).rounded(.up), bounds.width), h = s.height.map { min((Double($0) * zoom).rounded(.up), bounds.height) } ?? bounds.height
            f = CGRect(x: ((bounds.width - w) / 2).rounded(), y: s.height == nil ? 0 : (edge + max(0, room.height - h) / 2).rounded(), width: w, height: stretched.map { Double($0) } ?? h)
        } else {
            zoom = page.zoom
            f = CGRect(x: 0, y: 0, width: bounds.width, height: stretched ?? bounds.height)
        }
        if page.view.pageZoom != zoom { page.view.pageZoom = zoom }
        let round: CGFloat = (screen ?? page.screen)?.height == nil ? 0 : 12
        if holder.layer?.cornerRadius != round {
            holder.layer?.cornerRadius = round
            holder.layer?.cornerCurve = .continuous
            holder.layer?.masksToBounds = round > 0
        }
        if holder.frame != f {
            holder.frame = f
            // What the pointer was at is somewhere else now.
            hand.removeAllAnimations(); ring.removeAllAnimations()
            // The tools beside it, if they are there, follow the page by themselves.
            if holder.subviews.count == 1 { page.view.frame = holder.bounds } else { holder.resizeSubviews(withOldSize: .zero) }
        } else if holder.subviews.count == 1, page.view.frame != holder.bounds { page.view.frame = holder.bounds }
        still?.frame = bounds
        tell()
    }
    private var moves: AnyCancellable?
    private func tell() {
        guard stretched == nil, page.view.superview === holder else { return }
        let f = convert(page.view.frame, from: holder)
        DispatchQueue.main.async { [page] in if page.placed != f { page.placed = f } }
    }

    // MARK: All of a page as a picture

    /// Shows the page as it is now, whatever happens to it.
    func freeze() async {
        guard let image = try? await page.view.takeSnapshot(configuration: nil) else { return }
        let v = NSImageView(frame: holder.frame)
        v.image = image
        v.imageScaling = .scaleAxesIndependently
        addSubview(v)
        still = v
    }
    func stretch(to height: CGFloat) { stretched = height; needsLayout = true; layoutSubtreeIfNeeded() }
    func thaw() {
        stretched = nil
        needsLayout = true
        layoutSubtreeIfNeeded()
        let v = still
        still = nil
        // The page needs a moment to be as it was.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { v?.removeFromSuperview() }
    }

    // MARK: What an agent does

    /// The pointer goes to what is used, and a line comes around it, for whoever
    /// looks. Both are gone by themselves.
    func mark(_ at: CGRect) {
        let o = convert(page.view.frame, from: holder).origin
        point(to: CGPoint(x: o.x + at.midX, y: o.y + at.midY))
        let r = at.insetBy(dx: -4, dy: -4).offsetBy(dx: o.x, dy: o.y)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.frame = bounds
        ring.path = CGPath(roundedRect: r, cornerWidth: min(8, r.height / 2), cornerHeight: min(8, r.height / 2), transform: nil)
        CATransaction.commit()
        let a = CAKeyframeAnimation(keyPath: "opacity")
        a.values = [0, 1, 1, 0]
        a.keyTimes = [0, 0.12, 0.6, 1]
        a.duration = 1.1
        a.beginTime = CACurrentMediaTime() + 0.18
        a.fillMode = .backwards
        ring.add(a, forKey: "mark")
    }
    private func point(to p: CGPoint) {
        let was = hand.presentation()?.position ?? hand.position, isThere = (hand.presentation()?.opacity ?? 0) > 0.05
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        hand.position = p
        CATransaction.commit()
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let go = CASpringAnimation(perceptualDuration: 0.34, bounce: 0.12)
            go.keyPath = "position"
            // The first time from a little way off, so that it is seen to come.
            go.fromValue = isThere ? was : CGPoint(x: p.x + 46, y: p.y + 60)
            hand.add(go, forKey: "go")
            let press = CAKeyframeAnimation(keyPath: "transform.scale")
            press.values = [1, 1, 0.84, 1]
            press.keyTimes = [0, 0.5, 0.68, 1]
            press.duration = 0.55
            hand.add(press, forKey: "press")
        }
        let stay = CAKeyframeAnimation(keyPath: "opacity")
        stay.values = [isThere ? 1 : 0, 1, 1, 0]
        stay.keyTimes = [0, 0.04, 0.85, 1]
        stay.duration = 3.2
        hand.add(stay, forKey: "stay")
    }
}

struct PageView: NSViewRepresentable {
    @ObservedObject var page: WebPage
    let about: String
    var screen: PageScreen?

    final class Coordinator { var seen: UUID? }
    func makeCoordinator() -> Coordinator { .init() }
    func makeNSView(context: Context) -> PageFrame {
        context.coordinator.seen = page.touch?.id
        let f = PageFrame(page)
        f.screen = screen
        page.frame = f
        f.take()
        return f
    }
    static func dismantleNSView(_ f: PageFrame, coordinator: Coordinator) { if f.page.frame === f { f.page.frame = nil } }
    func updateNSView(_ f: PageFrame, context: Context) {
        f.take()
        f.screen = screen
        f.needsLayout = true
        page.view.setAccessibilityLabel(about)
        if let t = page.touch, t.id != context.coordinator.seen { context.coordinator.seen = t.id; f.mark(t.at) }
    }
}

extension View {
    /// For a panel of glass over a page, which can be light and dark behind the same one:
    /// what the glass takes up is more even then, and its text stays readable.
    func overPage(corner: CGFloat) -> some View { background(RoundedRectangle(cornerRadius: corner, style: .continuous).fill(.background.opacity(0.8))) }
}
