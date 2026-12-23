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
        let whole = CGFloat(side), widest = whole * 0.13, reach = (whole - widest) / 2
        for dot in dots.sorted(by: { $0.near < $1.near }) {
            let d = widest * (0.5 + 0.5 * dot.near)
            c.setFillColor(gray: dark ? 1 : 0, alpha: 0.18 + 0.77 * dot.near)
            c.fillEllipse(in: CGRect(x: whole / 2 + dot.x * reach - d / 2, y: whole / 2 + dot.y * reach - d / 2,
                                     width: d, height: d))
        }
        return c.makeImage()
    }
}

/// Where the sphere's dots are at a moment: the 26 outer pieces of a cube,
/// pushed out onto a sphere.
enum DotCube {
    struct Dot {
        /// -1…1 across the mark, and 0…1 from the far side to the near.
        var x, y, near: Double
    }

    /// One layer of the cube, turned a quarter.
    private struct Turn { let axis: Int, layer: Int, way: Double }
    private static let turns = [Turn(axis: 1, layer: 1, way: 1), Turn(axis: 0, layer: 1, way: -1),
                                Turn(axis: 2, layer: 1, way: 1), Turn(axis: 1, layer: -1, way: -1),
                                Turn(axis: 0, layer: -1, way: 1)]
    private static let turn = 0.5, rest = 0.14, gather = 0.6, hold = 0.9
    private static var turning: Double { Double(turns.count) * (turn + rest) }
    static var period: Double { turning + 2 * gather + hold }
    /// The dots of the line; the sphere's fall together into them.
    static let line = 5

    private static let pieces: [SIMD3<Double>] = {
        let r = [-1.0, 0, 1]
        return r.flatMap { x in r.flatMap { y in r.map { SIMD3(x, y, $0) } } }.filter { $0 != .zero }
    }()

    static func dots(at time: Double) -> [Dot] {
        // Which places the pieces have reached, and the turn under way.
        var cube = pieces, live: (Turn, Double)?
        for (i, t) in turns.enumerated() {
            let begun = time - Double(i) * (turn + rest)
            if begun >= turn { cube = cube.map { on($0, t) ? spun($0, t.axis, t.way * .pi / 2).rounded(.toNearestOrAwayFromZero) : $0 } }
            else if begun > 0 { live = (t, ease(begun / turn)) }
        }
        // The whole of it turns once a period, seen from a little above.
        let view = 2 * Double.pi * time / period
        let sphere = cube.map { piece -> Dot in
            var p = piece / (piece * piece).sum().squareRoot()
            if let (t, done) = live, on(piece, t) { p = spun(p, t.axis, t.way * done * .pi / 2) }
            p = spun(spun(p, 1, view), 0, 0.5)
            return Dot(x: p.x, y: p.y, near: (p.z + 1) / 2)
        }
        let since = time - turning
        guard since > 0 else { return sphere }
        let lined = since < gather ? ease(since / gather) : ease(min(1, (period - time) / gather))
        // Left to right as they stand, so none cross.
        let order = sphere.indices.sorted { sphere[$0].x < sphere[$1].x }
        var dots = sphere
        for (place, i) in order.enumerated() {
            let slot = Double(place * line / order.count), x = slot / Double(line - 1) * 2 - 1
            // One ripple runs along the line while it holds.
            let along = (since - gather) / hold * 1.6 - 0.3 - slot / Double(line - 1)
            let y = abs(along) < 0.3 ? 0.42 * pow(cos(along / 0.3 * .pi / 2), 2) : 0
            let from = sphere[i]
            dots[i] = Dot(x: from.x + (x - from.x) * lined, y: from.y + (y - from.y) * lined,
                          near: from.near + (0.95 - from.near) * lined)
        }
        return dots
    }

    private static func on(_ p: SIMD3<Double>, _ t: Turn) -> Bool { Int(p[t.axis].rounded()) == t.layer }

    private static func spun(_ p: SIMD3<Double>, _ axis: Int, _ angle: Double) -> SIMD3<Double> {
        let a = (axis + 1) % 3, b = (axis + 2) % 3, s = sin(angle), c = cos(angle)
        var q = p
        q[a] = p[a] * c - p[b] * s
        q[b] = p[a] * s + p[b] * c
        return q
    }

    private static func ease(_ t: Double) -> Double { t < 0.5 ? 4 * t * t * t : 1 - pow(2 - 2 * t, 3) / 2 }
}
