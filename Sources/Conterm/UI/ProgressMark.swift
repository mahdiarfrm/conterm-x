import AppKit
import SwiftUI

/// Work going on, as a small ring: filled to `percent` when that is known,
/// else an arc that turns.
///
/// The turning is a Core Animation that steps ten times a second, played by
/// the render server. A SwiftUI loop would redraw the pane's whole overlay
/// every frame, and a smooth turn makes the compositor redraw at the
/// display's full rate for as long as an agent works.
struct ProgressMark: View {
    let color: Color
    var percent: Int? = nil

    @Environment(\.controlActiveState) private var activeState
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var systemLite = false

    /// Only where it can be seen, and when the Mac isn't saving power.
    private var turns: Bool {
        percent == nil && activeState == .key && !reduceMotion && !systemLite
    }

    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.3), lineWidth: 1.5)
            if turns {
                TurningArc()
            } else {
                Circle()
                    .trim(from: 0, to: percent.map { CGFloat($0) / 100 } ?? 0.3)
                    .stroke(color, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
        }
        .frame(width: Theme.ui(9), height: Theme.ui(9))
        .onReceive(SystemPressure.shared.$wantsLowAnimation) { systemLite = $0 }
        .accessibilityHidden(true)
    }
}

private struct TurningArc: NSViewRepresentable {
    func makeNSView(context: Context) -> TurningArcView { TurningArcView() }
    func updateNSView(_ view: TurningArcView, context: Context) {}
}

private final class TurningArcView: NSView {
    private let arc = CAShapeLayer()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        arc.fillColor = nil
        arc.lineWidth = 1.5
        arc.lineCap = .round
        layer?.addSublayer(arc)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        arc.frame = bounds
        arc.path = CGPath(ellipseIn: bounds, transform: nil)
        arc.strokeEnd = 0.3
        CATransaction.commit()
        startTurning()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        startTurning()
    }

    override func updateLayer() { recolor() }
    override var wantsUpdateLayer: Bool { true }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        recolor()
    }

    private func recolor() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            arc.strokeColor = NSColor.secondaryLabelColor.cgColor
        }
    }

    private func startTurning() {
        guard window != nil, arc.animation(forKey: "turn") == nil else { return }
        let steps = 10
        let turn = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        turn.values = (0..<steps).map { -2 * Double.pi * Double($0) / Double(steps) }
        turn.calculationMode = .discrete
        turn.duration = 1
        turn.repeatCount = .infinity
        turn.isRemovedOnCompletion = false
        turn.preferredFrameRateRange = CAFrameRateRange(minimum: 8, maximum: 15, preferred: 10)
        arc.add(turn, forKey: "turn")
    }
}
