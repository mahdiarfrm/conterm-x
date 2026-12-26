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

    /// A pane that fills its tab, or goes back to its place: most of the way
    /// is taken at once, and the rest springs from the side it was on.
    static func zoom(_ view: NSView, from old: CGRect) {
        let new = view.frame, grows = new.width * new.height > old.width * old.height
        let shift = CGSize(width: (old.midX - new.midX) * 0.2, height: (old.midY - new.midY) * 0.2)
        spring(view, scale: grows ? 0.88 : 1.08, shift: shift, damping: 24)
    }

    /// The tab that comes to the front, from the side it has in the list.
    static func surface(_ view: NSView, forward: Bool? = nil, down: Bool = false) {
        let way: CGFloat = forward.map { $0 ? 26 : -26 } ?? 0
        spring(view, scale: 0.985, shift: down ? CGSize(width: 0, height: way) : CGSize(width: way, height: 0), damping: 26)
    }

    /// Text landed in it.
    static func dip(_ view: NSView) { spring(view, scale: 0.992, damping: 13) }

    /// How long the quick terminal takes to leave.
    static var dropOut: TimeInterval { enabled ? 0.2 : 0.12 }

    /// The quick terminal comes down from the screen's top edge, or goes back
    /// up behind it. With less motion it only fades.
    static func drop(_ view: NSView, in arriving: Bool) {
        guard let layer = view.layer else { return }
        let away = view.bounds.height * (view.superview?.isFlipped == true ? -1 : 1)
        // From where it is, when turned round on the way.
        let from = layer.presentation()
        layer.removeAnimation(forKey: "drop")
        let animation: CABasicAnimation
        if enabled {
            let spring = CASpringAnimation(keyPath: "transform.translation.y")
            spring.stiffness = 300
            spring.damping = 32
            animation = arriving ? spring : CABasicAnimation(keyPath: "transform.translation.y")
            let moving = from?.value(forKeyPath: "transform.translation.y") as? CGFloat ?? 0
            animation.fromValue = arriving ? (moving == 0 ? away : moving) : moving
            animation.toValue = arriving ? 0 : away
            animation.duration = arriving ? spring.settlingDuration : dropOut
            if !arriving { animation.timingFunction = CAMediaTimingFunction(name: .easeIn) }
        } else {
            animation = CABasicAnimation(keyPath: "opacity")
            animation.fromValue = arriving ? 0 : 1
            animation.toValue = arriving ? 1 : 0
            animation.duration = dropOut
        }
        // It stays away until the window is taken off screen.
        if !arriving {
            animation.fillMode = .forwards
            animation.isRemovedOnCompletion = false
        }
        layer.add(animation, forKey: "drop")
    }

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
