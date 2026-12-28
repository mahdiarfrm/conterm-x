import AppKit
import SwiftUI

/// A dim, blurred light that wanders behind something. Behind a capsule, which
/// is glass, it shines out around it. A row in a list has others right above and
/// below, so there it stays within the row.
///
/// Core Animation plays it, as with `AttentionPulse`, since news may wait for
/// hours: the app does nothing for a frame of it.
struct DriftingLight: NSViewRepresentable {
    var color: NSColor
    /// That of a row. Nil for a capsule.
    var corner: CGFloat?
    /// How bright it is where it is brightest.
    var strength: Float
    /// At rest it lies evenly around the shape.
    var moves: Bool

    func makeNSView(context: Context) -> DriftingLightView { DriftingLightView() }
    func updateNSView(_ view: DriftingLightView, context: Context) { view.show(self) }
}

final class DriftingLightView: NSView {
    /// How far it reaches beyond the shape.
    private static let reach: CGFloat = 9
    /// Points a second, so a wide row's light is no faster than a small tab's.
    private static let speed: CGFloat = 38

    private var spec: DriftingLight?
    private let halo = CALayer()
    /// The second is on the far side and fainter, so there is never a dark half.
    private let spots = [CAGradientLayer(), CAGradientLayer()]
    private var drawn: CGRect = .null

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = false
        halo.shadowOffset = .zero
        halo.shadowRadius = Self.reach * 0.8
        layer?.addSublayer(halo)
        for s in spots {
            s.type = .radial
            s.startPoint = CGPoint(x: 0.5, y: 0.5)
            s.endPoint = CGPoint(x: 1, y: 1)
            layer?.addSublayer(s)
        }
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// Decoration only: clicks go to whatever is underneath.
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(_ spec: DriftingLight) {
        guard spec.color != self.spec?.color || spec.corner != self.spec?.corner || spec.strength != self.spec?.strength || spec.moves != self.spec?.moves else { return }
        self.spec = spec
        drawn = .null
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let spec, bounds != drawn, bounds.width > 0, bounds.height > 0 else { return }
        drawn = bounds
        let radius = min(spec.corner ?? .infinity, bounds.height / 2), isRow = spec.corner != nil
        let edge = RoundedRectangle(cornerRadius: radius, style: .continuous).path(in: bounds).cgPath
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.cornerRadius = isRow ? radius : 0
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = isRow
        layer?.backgroundColor = isRow ? spec.color.withAlphaComponent(CGFloat(spec.strength) * (spec.moves ? 0.14 : 0.3)).cgColor : nil
        halo.isHidden = isRow
        halo.frame = bounds
        halo.shadowPath = edge
        halo.shadowColor = spec.color.cgColor
        halo.shadowOpacity = spec.strength * (spec.moves ? 0.3 : 0.7)
        // The curve of a blur, so that no ring shows where it ends.
        let fall: [(CGFloat, CGFloat)] = [(0, 1), (0.2, 0.88), (0.4, 0.58), (0.6, 0.27), (0.8, 0.07), (1, 0)]
        let size = isRow ? CGSize(width: bounds.width * 0.8, height: bounds.height * 2.6)
            : CGSize(width: min((bounds.height + 2 * Self.reach) * 1.9, bounds.width + 2 * Self.reach), height: bounds.height + 2 * Self.reach)
        for (i, s) in spots.enumerated() {
            s.bounds = CGRect(origin: .zero, size: size)
            s.colors = fall.map { spec.color.withAlphaComponent(spec.color.alphaComponent * $0.1).cgColor }
            s.locations = fall.map { NSNumber(value: Double($0.0)) }
            s.opacity = spec.strength * (i == 0 ? 1 : 0.45) * (isRow ? 0.6 : 1)
            s.isHidden = !spec.moves
        }
        CATransaction.commit()
        drift()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        drift()
    }

    private func drift() {
        for s in spots { s.removeAnimation(forKey: "drift") }
        guard window != nil, let spec, spec.moves, drawn.width > 0 else { return }
        // Well inside, or most of it would be lost beyond the shape.
        let way = drawn.insetBy(dx: min(drawn.width, drawn.height) * 0.45, dy: drawn.height * (spec.corner == nil ? 0.22 : 0.1))
        let radius = min(way.width, way.height) / 2
        let path = CGPath(roundedRect: way, cornerWidth: radius, cornerHeight: radius, transform: nil)
        let length = 2 * (way.width + way.height) - (8 - 2 * .pi) * radius
        let lap = max(5, Double(length / Self.speed))
        for (i, s) in spots.enumerated() {
            let a = CAKeyframeAnimation(keyPath: "position")
            a.path = path
            a.calculationMode = .paced
            a.duration = lap
            a.repeatCount = .infinity
            a.isRemovedOnCompletion = false
            // A slow, soft thing looks the same at 30 frames and costs half.
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
            // By the shared clock, so it goes on where it was after a resize.
            let now = s.convertTime(CACurrentMediaTime(), from: nil)
            a.beginTime = now - fmod(now, lap) - (i == 0 ? 0 : lap / 2)
            s.add(a, forKey: "drift")
        }
    }
}
