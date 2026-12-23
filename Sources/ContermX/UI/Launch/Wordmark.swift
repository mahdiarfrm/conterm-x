import AppKit
import SwiftUI

/// The Conterm X wordmark at a given height: the script filled with `style`,
/// the warm cream on a dark page, ink on a light one, and the X in graphite
/// glass. All images share a canvas; scripts/wordmark.swift draws them.
struct WelcomeWordmark: View {
    let style: AnyShapeStyle
    let height: CGFloat
    var isSharp = true

    static let image = load("text-logo", template: true)

    fileprivate static func load(_ name: String, template: Bool) -> NSImage {
        guard let url = Bundle.main.url(forResource: name, withExtension: "png"),
              let image = NSImage(contentsOf: url) else { return NSImage(size: .zero) }
        image.isTemplate = template
        return image
    }

    private static var fitted: [String: NSImage] = [:]

    /// The artwork at twice `height`, scaled once and well: scaled at draw
    /// time to a small size, its edges alias.
    fileprivate static func fit(_ image: NSImage, _ height: CGFloat?) -> NSImage {
        guard let height, height < 120, image.size.height > 0 else { return image }
        let key = "\(ObjectIdentifier(image).hashValue) \(height)"
        if let done = fitted[key] { return done }
        let size = CGSize(width: height * image.size.width / image.size.height, height: height)
        guard let source = image.cgImage(forProposedRect: nil, context: nil, hints: nil),
              let c = CGContext(data: nil, width: Int(size.width * 2), height: Int(size.height * 2), bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        else { return image }
        c.interpolationQuality = .high
        c.draw(source, in: CGRect(x: 0, y: 0, width: c.width, height: c.height))
        guard let small = c.makeImage() else { return image }
        let result = NSImage(cgImage: small, size: size)
        result.isTemplate = image.isTemplate
        fitted[key] = result
        return result
    }

    /// Width over height of the artwork.
    static var aspect: CGFloat {
        let size = image.size
        return size.height > 0 ? size.width / size.height : 4
    }

    var width: CGFloat { height * Self.aspect }

    var body: some View {
        ZStack {
            GlassLetter(isSharp: isSharp, height: height)
            Image(nsImage: Self.fit(Self.image, height))
                .resizable()
                .interpolation(.high)
                .renderingMode(.template)
                .foregroundStyle(style)
        }
        .frame(width: width, height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Conterm X")
    }
}

/// The lit X alone, for sizes where scaling the full artwork down at draw time
/// would alias: resampled once, with its transparent canvas cropped away.
@MainActor
enum SmallLetter {
    nonisolated static let height: CGFloat = 26
    static let onDark = make(GlassLetter.onDark)
    static let onLight = make(GlassLetter.onLight)

    private static func make(_ base: NSImage) -> NSImage {
        let layers = [base, GlassLetter.lit].compactMap { $0.cgImage(forProposedRect: nil, context: nil, hints: nil) }
        guard let first = layers.first, let box = opaqueBounds(first) else { return base }
        let scale: CGFloat = 3, size = CGSize(width: height * box.width / box.height, height: height)
        guard let c = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale), bitsPerComponent: 8,
                                bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return base }
        c.interpolationQuality = .high
        for image in layers.compactMap({ $0.cropping(to: box) }) {
            c.draw(image, in: CGRect(x: 0, y: 0, width: c.width, height: c.height))
        }
        return c.makeImage().map { NSImage(cgImage: $0, size: size) } ?? base
    }

    private static func opaqueBounds(_ image: CGImage) -> CGRect? {
        let w = image.width, h = image.height
        var alpha = [UInt8](repeating: 0, count: w * h)
        guard let c = CGContext(data: &alpha, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return nil }
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        let used = alpha.indices.filter { alpha[$0] > 24 }
        guard let top = used.first.map({ $0 / w }), let bottom = used.last.map({ $0 / w }),
              let left = used.map({ $0 % w }).min(), let right = used.map({ $0 % w }).max() else { return nil }
        return CGRect(x: left, y: top, width: right - left + 1, height: bottom - top + 1)
    }
}

/// The X. Graphite, except that now and then its thin stroke is drawn in
/// violet glass, from foot to head behind the heavy one, and goes again.
struct GlassLetter: View {
    /// Out of its blur. The violet waits for it, or nobody would see it come.
    let isSharp: Bool
    /// Keeps the violet once it is drawn in, instead of returning to graphite.
    var staysLit = false
    /// Its canvas's height, where that is fixed and small.
    var height: CGFloat?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var still
    /// 0 is graphite, 1 the violet drawn in, 2 graphite again.
    @State private var flow: CGFloat = 0

    static let onDark = WelcomeWordmark.load("text-logo-x", template: false)
    static let onLight = WelcomeWordmark.load("text-logo-x-ink", template: false)
    static let lit = WelcomeWordmark.load("text-logo-x-lit", template: false)

    var body: some View {
        ZStack {
            picture(scheme == .dark ? Self.onDark : Self.onLight)
            picture(Self.lit)
                .modifier(Flow(at: flow))
        }
        // Rare enough to be a surprise.
        .task(id: isSharp && !still) {
            guard !(staysLit && flow == 1) else { return }
            flow = staysLit && isSharp && still ? 1 : 0
            guard isSharp, !still else { return }
            // The first is quick: the splash is over in under three seconds.
            var wait = 0.0, draw = LaunchIntro.violet
            while true {
                do {
                    try await Task.sleep(for: .seconds(wait))
                    withAnimation(.easeInOut(duration: draw)) { flow = 1 }
                    if staysLit { return }
                    try await Task.sleep(for: .seconds(draw + 1.6))
                    withAnimation(.easeInOut(duration: 1.9)) { flow = 2 }
                    try await Task.sleep(for: .seconds(2))
                } catch { return }
                flow = 0
                wait = .random(in: 8...16)
                draw = 1.2
            }
        }
    }

    private func picture(_ image: NSImage) -> some View {
        Image(nsImage: WelcomeWordmark.fit(image, height)).resizable().interpolation(.high)
    }

    /// Draws the violet in behind a slanting front, then takes it away behind
    /// another. A glint rides on each.
    private struct Flow: ViewModifier, @preconcurrency Animatable {
        var at: CGFloat
        var animatableData: CGFloat {
            get { at }
            set { at = newValue }
        }
        private static let soft: CGFloat = 0.05

        func body(content: Content) -> some View {
            // How far each front has got; both start and end off the letter.
            let front = min(at, 1) * (1 + Self.soft), back = max(at - 1, 0) * (1 + Self.soft)
            content
                .overlay {
                    if at > 0, at < 2, at != 1 { glint(at < 1 ? front : back).mask(content) }
                }
                .mask { band(from: back, to: front) }
        }

        private func band(from: CGFloat, to: CGFloat) -> some View {
            slanted([.init(color: .clear, location: from - Self.soft), .init(color: .black, location: from),
                     .init(color: .black, location: to - Self.soft), .init(color: .clear, location: to)])
        }

        private func glint(_ p: CGFloat) -> some View {
            let mid = p - Self.soft / 2
            return slanted([.init(color: .clear, location: mid - 0.09), .init(color: .white.opacity(0.85), location: mid),
                            .init(color: .clear, location: mid + 0.05)])
        }

        /// Across the letter, corner to corner: it fills the right end of the
        /// canvas. 0 and 1 are its ends, with room for a front beyond each.
        private func slanted(_ stops: [Gradient.Stop]) -> some View {
            var last: CGFloat = 0
            let fitted = stops.map { s -> Gradient.Stop in
                last = max(last, min((s.location + Self.soft) / (1 + 2 * Self.soft), 1))
                return .init(color: s.color, location: last)
            }
            return LinearGradient(stops: fitted, startPoint: UnitPoint(x: 0.72 - 0.25 * Self.soft, y: 1 + Self.soft),
                                  endPoint: UnitPoint(x: 0.97 + 0.25 * Self.soft, y: -Self.soft))
        }
    }
}

/// The line under the wordmark: mono, widely tracked, quiet.
struct WelcomeTagline: View {
    let light: Bool

    var body: some View {
        Text("a modern way to connect")
            .font(.system(size: 12, weight: .regular, design: .monospaced))
            .tracking(3)
            .foregroundStyle(WelcomeColor.tagline(light))
            .fixedSize()
    }
}

/// Brand colours the chrome palette doesn't carry.
enum WelcomeColor {
    /// The wordmark: warm cream (#F2EBDB), never a cold white, or
    /// ink on a light page.
    static func wordmark(_ light: Bool) -> AnyShapeStyle {
        light ? AnyShapeStyle(Color(red: 0.08, green: 0.09, blue: 0.12))
              : AnyShapeStyle(Color(red: 0.95, green: 0.92, blue: 0.86))
    }

    static func tagline(_ light: Bool) -> Color {
        light ? Color(red: 0.08, green: 0.09, blue: 0.12).opacity(0.5)
              : Color(red: 0.95, green: 0.91, blue: 0.82).opacity(0.55)
    }
}

/// The page under the splash: one sheet of glass over the window, thick
/// enough that the terminal under it is only light.
struct WelcomeGlass: View {
    let light: Bool

    var body: some View {
        Color.clear
            .glassBubble(.tinted(light ? .white : .black), in: Rectangle())
            .background(.regularMaterial)
            .allowsHitTesting(false)
    }
}
