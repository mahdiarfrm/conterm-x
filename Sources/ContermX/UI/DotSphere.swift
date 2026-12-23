import AppKit
import SwiftUI

/// An agent at work: a sphere of dots whose layers turn like a Rubik's cube,
/// that falls into a line for a moment and gathers again.
///
/// Every frame is drawn once and shared, and the render server plays them, so
/// an agent that works for hours costs the app nothing per frame.
struct DotSphere: View {
    var size: CGFloat = 18
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var systemLite = false

    var body: some View {
        Player(look: .init(size: size, scale: scale, dark: scheme == .dark), plays: !still && !systemLite)
            .frame(width: size, height: size)
            .onReceive(SystemPressure.shared.$wantsLowAnimation) { systemLite = $0 }
            .accessibilityHidden(true)
    }

    struct Look: Hashable {
        let size, scale: CGFloat
        let dark: Bool
    }

    private struct Player: NSViewRepresentable {
        let look: Look
        let plays: Bool
        func makeNSView(context: Context) -> PlayerView { PlayerView() }
        func updateNSView(_ view: PlayerView, context: Context) { view.show(look, plays: plays) }
    }

    private final class PlayerView: NSView {
        private var shown: (Look, Bool)?

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            layerContentsRedrawPolicy = .never
        }

        required init?(coder: NSCoder) { nil }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func show(_ look: Look, plays: Bool) {
            guard shown.map({ $0 != (look, plays) }) ?? true, let layer else { return }
            shown = (look, plays)
            let frames = DotSphere.frames(look)
            layer.contentsScale = look.scale
            layer.contents = frames[0]
            layer.removeAnimation(forKey: "play")
            guard plays else { return }
            let play = CAKeyframeAnimation(keyPath: "contents")
            play.values = frames
            play.calculationMode = .discrete
            play.duration = DotCube.period
            play.repeatCount = .infinity
            play.isRemovedOnCompletion = false
            layer.add(play, forKey: "play")
        }
    }

    // MARK: - Frames

    /// Slow enough for the compositor to rest between, and smooth at this size.
    private static let rate = 30.0
    @MainActor private static var drawn: [Look: [CGImage]] = [:]

    @MainActor private static func frames(_ look: Look) -> [CGImage] {
        if let frames = drawn[look] { return frames }
        let count = Int(DotCube.period * rate), side = Int((look.size * look.scale).rounded())
        let frames = (0..<count).compactMap { draw(DotCube.dots(at: Double($0) / Double(count) * DotCube.period), side, look.dark) }
        drawn[look] = frames
        return frames
    }

    private static func draw(_ dots: [DotCube.Dot], _ side: Int, _ dark: Bool) -> CGImage? {
        guard let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.interpolationQuality = .high
        let whole = CGFloat(side), widest = whole * 0.145, reach = (whole - widest) / 2
        guard let ball = DotBall.image(.init(repeating: dark ? 1 : 0.16), side: max(8, Int(widest.rounded(.up)))) else { return nil }
        for dot in dots.sorted(by: { $0.near < $1.near }) {
            let d = widest * (0.5 + 0.5 * dot.near) * DotBall.swell
            c.setAlpha(0.24 + 0.76 * dot.near)
            c.draw(ball, in: CGRect(x: whole / 2 + dot.x * reach - d / 2, y: whole / 2 + dot.y * reach - d / 2,
                                     width: d, height: d))
        }
        return c.makeImage()
    }
}
