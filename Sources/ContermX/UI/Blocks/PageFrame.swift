import AppKit
import SwiftUI
import WebKit

/// Where a page is shown: as wide as the pane, or as another screen would have
/// it. The page belongs to the pane's model and is only lent to this.
final class PageFrame: NSView {
    let page: WebPage
    /// What is seen while the page is as long as all that is on it.
    private var still: NSImageView?
    private var stretched: CGFloat?
    private let ring = CAShapeLayer()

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
    }
    required init?(coder: NSCoder) { nil }

    static func of(_ v: WKWebView) -> PageFrame? { v.superview as? PageFrame }

    /// The last that shows it has it.
    func take() {
        guard page.view.superview !== self else { return }
        addSubview(page.view)
        needsLayout = true
    }
    override var isFlipped: Bool { true }

    override func layout() {
        super.layout()
        guard page.view.superview === self, bounds.width > 0, bounds.height > 0 else { return }
        let wide = page.width.map { CGFloat($0) * page.zoom } ?? bounds.width
        // What is wider than the pane is made smaller, so that all of it is seen.
        let zoom = page.zoom * min(1, bounds.width / wide)
        if page.view.pageZoom != zoom { page.view.pageZoom = zoom }
        let w = min(wide, bounds.width).rounded()
        let f = CGRect(x: ((bounds.width - w) / 2).rounded(), y: 0, width: w, height: stretched ?? bounds.height)
        if page.view.frame != f { page.view.frame = f }
        still?.frame = bounds
    }

    // MARK: All of a page as a picture

    /// Shows the page as it is now, whatever happens to it.
    func freeze() async {
        guard let image = try? await page.view.takeSnapshot(configuration: nil) else { return }
        let v = NSImageView(frame: page.view.frame)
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

    /// A line around what was used, for whoever looks. It is gone by itself.
    func mark(_ at: CGRect) {
        let r = at.insetBy(dx: -4, dy: -4).offsetBy(dx: page.view.frame.minX, dy: page.view.frame.minY)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        ring.frame = bounds
        ring.path = CGPath(roundedRect: r, cornerWidth: min(8, r.height / 2), cornerHeight: min(8, r.height / 2), transform: nil)
        CATransaction.commit()
        let a = CAKeyframeAnimation(keyPath: "opacity")
        a.values = [0, 1, 1, 0]
        a.keyTimes = [0, 0.12, 0.6, 1]
        a.duration = 1.1
        ring.add(a, forKey: "mark")
    }
}

struct PageView: NSViewRepresentable {
    @ObservedObject var page: WebPage
    let about: String

    final class Coordinator { var seen: UUID? }
    func makeCoordinator() -> Coordinator { .init() }
    func makeNSView(context: Context) -> PageFrame {
        context.coordinator.seen = page.touch?.id
        let f = PageFrame(page)
        f.take()
        return f
    }
    func updateNSView(_ f: PageFrame, context: Context) {
        f.take()
        f.needsLayout = true
        page.view.setAccessibilityLabel(about)
        if let t = page.touch, t.id != context.coordinator.seen { context.coordinator.seen = t.id; f.mark(t.at) }
    }
}
