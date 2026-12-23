import AppKit
import QuartzCore

/// How the terminal itself moves. A pane takes its new frame at once, so its
/// shell is resized once and never mid-flight; only the picture of it then
/// springs from where it was.
@MainActor
enum PaneMotion {
    static var enabled: Bool {
        !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && !SystemPressure.shared.wantsLowAnimation
    }

    /// A new pane grows out of its middle.
    static func arrive(_ view: NSView) {
        spring(view, scale: 0.93, damping: 19)
        fade(view)
    }

    /// A pane that another made room for, or that took over room.
    static func move(_ view: NSView, from old: CGRect) {
        let shift = CGSize(width: old.minX - view.frame.minX, height: old.minY - view.frame.minY)
        if shift == .zero {
            spring(view, scale: 0.988, damping: 22)
        } else {
            spring(view, shift: shift, damping: 26)
        }
    }

    /// The tab that comes to the front.
    static func surface(_ view: NSView) { spring(view, scale: 0.985, damping: 24) }

    /// Text landed in it.
    static func dip(_ view: NSView) { spring(view, scale: 0.992, damping: 13) }

    private static func spring(_ view: NSView, scale: CGFloat = 1, shift: CGSize = .zero, damping: CGFloat) {
        guard enabled, let layer = view.layer, view.window != nil else { return }
        let animation = CASpringAnimation(keyPath: "transform")
        animation.fromValue = start(size: view.bounds.size, anchor: layer.anchorPoint, scale: scale, shift: shift)
        animation.toValue = CATransform3DIdentity
        animation.stiffness = 260
        animation.damping = damping
        animation.duration = animation.settlingDuration
        layer.add(animation, forKey: "motion")
    }

    /// Scaled about the middle, wherever the layer's anchor is: AppKit keeps
    /// it in a corner.
    static func start(size: CGSize, anchor: CGPoint, scale: CGFloat, shift: CGSize) -> CATransform3D {
        let dx = (0.5 - anchor.x) * size.width * (1 - scale), dy = (0.5 - anchor.y) * size.height * (1 - scale)
        return CATransform3DScale(CATransform3DMakeTranslation(dx + shift.width, dy + shift.height, 0), scale, scale, 1)
    }

    private static func fade(_ view: NSView) {
        guard enabled, let layer = view.layer else { return }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = 0
        animation.toValue = 1
        animation.duration = 0.18
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        layer.add(animation, forKey: "arrive")
    }
}
