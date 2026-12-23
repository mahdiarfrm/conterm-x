import AppKit
import SwiftUI

/// The shadow that lifts a pane off the window's glass. It is cut out under
/// the pane, which can be see-through, and ends with the gap, so it never
/// falls on the pane next to it.
final class PaneShadow: NSView {
    private let cast = CALayer(), cutout = CAShapeLayer()

    init() {
        super.init(frame: .zero)
        let root = CALayer()
        layer = root            // before `wantsLayer`: the layers here are ours
        wantsLayer = true
        cast.shadowColor = .black
        cast.shadowOpacity = 0.55
        cast.shadowRadius = 5
        cast.shadowOffset = CGSize(width: 0, height: -2)
        root.addSublayer(cast)
        cutout.fillRule = .evenOdd
        root.mask = cutout
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// Lays it around a pane at `card`, in the superview's coordinates.
    func fit(_ card: CGRect, corner: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let gap = Glass.gap
        frame = card.insetBy(dx: -gap, dy: -gap)
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
            .path(in: bounds.insetBy(dx: gap, dy: gap)).cgPath
        let around = CGMutablePath()
        around.addRect(bounds)
        around.addPath(shape)
        cast.frame = bounds
        cast.shadowPath = shape
        cutout.frame = bounds
        cutout.path = around
    }
}
