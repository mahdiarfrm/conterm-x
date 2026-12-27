import AppKit
import SwiftUI

/// The light behind the welcome: five large soft fields, white and silver on
/// near-black or graphite on white, in an arrangement of their own for each
/// page. The render server moves them, so they cost the app nothing at rest.
struct StageLight: NSViewRepresentable {
    enum Scene: Equatable { case dark, gathered, page(WelcomeFlow.Page), away }

    let scene: Scene
    let light: Bool
    let still: Bool

    func makeNSView(context: Context) -> FieldsView { FieldsView() }
    func updateNSView(_ view: FieldsView, context: Context) { view.show(self) }

    struct Field { let x, y, size: CGFloat; let strength: Float; let white: CGFloat }

    static func fields(_ page: WelcomeFlow.Page) -> [Field] {
        func f(_ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ strength: Float, _ white: CGFloat = 1) -> Field {
            Field(x: x, y: y, size: size, strength: strength, white: white)
        }
        return switch page {
case .welcome: [f(0.12, 0.16, 0.70, 0.58), f(0.66, 0.04, 0.60, 0.40, 0.75), f(0.96, 0.66, 0.66, 0.60),
                        f(0.44, 1.02, 0.60, 0.44, 0.75), f(0.02, 0.84, 0.46, 0.28, 0.85)]
        case .look: [f(0.74, 0.20, 0.66, 0.52), f(0.92, 0.70, 0.58, 0.42, 0.75), f(0.56, 0.90, 0.58, 0.46),
                     f(0.04, 0.10, 0.52, 0.30, 0.7), f(0.40, 0.46, 0.40, 0.16, 0.8)]
        case .devices: [f(0.80, 0.26, 0.64, 0.46), f(0.62, 0.78, 0.68, 0.46, 0.8), f(0.96, 0.62, 0.52, 0.40),
                        f(0.08, 0.92, 0.54, 0.34, 0.75), f(0.30, 0.10, 0.42, 0.20, 0.7)]
        case .agents: [f(0.78, 0.32, 0.60, 0.56), f(0.60, 0.84, 0.64, 0.40, 0.7), f(0.98, 0.76, 0.52, 0.38),
                       f(0.06, 0.86, 0.52, 0.32, 0.8), f(0.22, 0.18, 0.44, 0.20, 0.7)]
        case .access: [f(0.72, 0.36, 0.64, 0.50), f(0.94, 0.80, 0.58, 0.42, 0.75), f(0.54, 0.96, 0.56, 0.36, 0.8),
                       f(0.10, 0.12, 0.50, 0.30, 0.75), f(0.26, 0.70, 0.42, 0.18, 0.7)]
        case .ready: [f(0.30, 0.16, 0.62, 0.46), f(0.80, 0.18, 0.62, 0.42, 0.85), f(0.72, 0.80, 0.62, 0.40, 0.75),
                      f(0.28, 0.82, 0.56, 0.42), f(0.50, 0.55, 0.46, 0.18, 0.7)]
        }
    }

    final class FieldsView: NSView {
        private let fields = (0..<5).map { _ in CALayer() }
        private var shown: (Scene, Bool, CGSize, Bool)?
        private var page = WelcomeFlow.Page.welcome

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            layer?.masksToBounds = true
            for field in fields { field.contentsGravity = .resize; layer?.addSublayer(field) }
        }

        required init?(coder: NSCoder) { nil }
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func layout() { super.layout(); if let s = shown { show(scene: s.0, light: s.1, still: s.3) } }

        func show(_ v: StageLight) { show(scene: v.scene, light: v.light, still: v.still) }

        private func show(scene: Scene, light: Bool, still: Bool) {
            guard bounds.width > 0 else { shown = (scene, light, .zero, still); return }
            if let s = shown, s.0 == scene, s.1 == light, s.2 == bounds.size, s.3 == still { return }
            let resized = shown?.2 != bounds.size
            shown = (scene, light, bounds.size, still)
            if case .page(let p) = scene { page = p }
            let side = max(bounds.width, bounds.height)
            for (i, (layer, f)) in zip(fields, StageLight.fields(page)).enumerated() {
                var at = CGPoint(x: f.x, y: f.y), size = f.size * 1.25, opacity = light ? f.strength * 0.85 : f.strength
                switch scene {
                case .page: break
                case .dark: opacity = 0; fallthrough
                case .gathered:
                    // Pulled in to where the letter comes together.
                    at = CGPoint(x: 0.5 + (f.x - 0.5) * 0.25, y: 0.45 + (f.y - 0.45) * 0.25)
                    size *= 0.5
                case .away:
                    let dx = f.x - 0.5, dy = f.y - 0.5, length = max((dx * dx + dy * dy).squareRoot(), 0.05)
                    at = CGPoint(x: f.x + dx / length * 1.3, y: f.y + dy / length * 1.3)
                    size *= 1.3
                }
                CATransaction.begin()
                CATransaction.setDisableActions(true)
                layer.contents = Self.disc(white: light ? 0.32 - 0.2 * (f.white - 0.7) : f.white)
                let position = CGPoint(x: bounds.width * at.x, y: bounds.height * at.y)
                let box = CGRect(x: 0, y: 0, width: side * size, height: side * size)
                if !resized {
                    let slow = scene == .away
                    spring(layer, "position", NSValue(point: position), slow, Double(i) * 0.03)
                    spring(layer, "bounds", NSValue(rect: box), slow, Double(i) * 0.03)
                    let fade = CABasicAnimation(keyPath: "opacity")
                    fade.fromValue = layer.presentation()?.opacity ?? layer.opacity
                    fade.duration = 0.7
                    layer.add(fade, forKey: "fade")
                }
                layer.position = position
                layer.bounds = box
                layer.opacity = opacity
                CATransaction.commit()
                drift(layer, i, still ? 0 : side * 0.05)
            }
        }

        private func spring(_ layer: CALayer, _ key: String, _ to: NSValue, _ slow: Bool, _ delay: Double) {
            let a = CASpringAnimation(perceptualDuration: slow ? 1.1 : 1.5, bounce: slow ? 0 : 0.12)
            a.keyPath = key
            a.fromValue = (layer.presentation() ?? layer).value(forKeyPath: key)
            a.toValue = to
            a.duration = a.settlingDuration
            a.beginTime = CACurrentMediaTime() + delay
            a.fillMode = .backwards
            layer.add(a, forKey: key)
        }

        /// A slow wander about its place, at a pace of its own.
        private func drift(_ layer: CALayer, _ i: Int, _ reach: CGFloat) {
            guard reach > 0 else { return layer.removeAnimation(forKey: "x") }
            guard layer.animation(forKey: "x") == nil else { return }
            for (key, seconds, way) in [("x", 11.0 + Double(i) * 2.3, i % 2 == 0 ? 1.0 : -1), ("y", 14.0 - Double(i) * 1.1, i % 3 == 0 ? -1.0 : 1)] {
                let a = CABasicAnimation(keyPath: "position.\(key)")
                a.isAdditive = true
                a.fromValue = -reach * way
                a.toValue = reach * way
                a.duration = seconds
                a.autoreverses = true
                a.repeatCount = .infinity
                a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                a.isRemovedOnCompletion = false
                // Counted from one fixed moment, so two copies of the scene
                // are always in step.
                a.beginTime = 1
                layer.add(a, forKey: key)
            }
        }

        private static var discs: [CGFloat: CGImage] = [:]
        /// Round and soft all the way: what a blurred circle looks like,
        /// without blurring one on every frame.
        private static func disc(white: CGFloat) -> CGImage? {
            if let d = discs[white] { return d }
            let n = 256
            let stops = (0...24).map { CGFloat($0) / 24 }
            let colors = stops.map { r in
                CGColor(gray: white, alpha: pow(cos(r * .pi / 2), 2.8))
            }
            guard let c = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
                  let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: stops) else { return nil }
            let mid = CGPoint(x: n / 2, y: n / 2)
            c.drawRadialGradient(g, startCenter: mid, startRadius: 0, endCenter: mid, endRadius: CGFloat(n) / 2, options: [])
            discs[white] = c.makeImage()
            return discs[white]
        }
    }
}

/// A fine still grain over the light: it reads as a surface, and hides the
/// steps between so few greys.
struct StageGrain: View {
    let light: Bool

    private static let tile: NSImage = {
        let n = 128
        let bytes = (0..<n * n).flatMap { _ -> [UInt8] in
            let v = UInt8.random(in: 0...255)
            return [v, v, v, 255]
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let image = CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { return NSImage(size: .zero) }
        return NSImage(cgImage: image, size: NSSize(width: n / 2, height: n / 2))
    }()

    var body: some View {
        Image(nsImage: Self.tile)
            .resizable(resizingMode: .tile)
            .opacity(light ? 0.03 : 0.028)
            .allowsHitTesting(false)
    }
}
