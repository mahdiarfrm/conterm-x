import AppKit
import SwiftUI

/// Something runs, shown by a figure of dots that never stops.
///
/// Every frame is drawn once and shared, and the render server plays them, so
/// what goes on for hours costs the app nothing per frame.
struct DotMotion: View {
    let figure: DotFigure
    var size: CGFloat = 18
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var systemLite = false

    init(_ figure: DotFigure, size: CGFloat = 18) { self.figure = figure; self.size = size }

    var body: some View {
        Player(look: .init(figure: figure, size: size, scale: scale, dark: scheme == .dark), plays: !still && !systemLite)
            .frame(width: size, height: size)
            .onReceive(SystemPressure.shared.$wantsLowAnimation) { systemLite = $0 }
            .accessibilityHidden(true)
    }

    struct Look: Hashable {
        let figure: DotFigure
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
            let frames = DotMotion.frames(look)
            layer.contentsScale = look.scale
            layer.contents = frames[0]
            layer.removeAnimation(forKey: "play")
            guard plays else { return }
            let play = CAKeyframeAnimation(keyPath: "contents")
            play.values = frames
            play.calculationMode = .discrete
            play.duration = look.figure.period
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
        let count = Int(look.figure.period * rate), side = Int((look.size * look.scale).rounded())
        let spots = (0..<count).map { look.figure.spots(at: Double($0) / Double(count)) }
        // Of all of them, or the figure would swell and shrink with its dots.
        let widest = spots.joined().map(\.size).max() ?? 0
        let frames = spots.compactMap { draw($0, side, widest, look.dark) }
        drawn[look] = frames
        return frames
    }

    private static func draw(_ spots: [DotFigure.Spot], _ side: Int, _ widest: CGFloat, _ dark: Bool) -> CGImage? {
        guard let c = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let whole = CGFloat(side), reach = whole * (1 - widest) / 2
        for spot in spots {
            let d = whole * spot.size
            c.setFillColor(gray: dark ? 1 : 0, alpha: spot.light)
            let place = CGRect(x: whole / 2 + spot.x * reach - d / 2, y: whole / 2 + spot.y * reach - d / 2, width: d, height: d)
            if spot.isSquare { c.addPath(CGPath(roundedRect: place, cornerWidth: d * 0.28, cornerHeight: d * 0.28, transform: nil)); c.fillPath() }
            else { c.fillEllipse(in: place) }
        }
        return c.makeImage()
    }
}
