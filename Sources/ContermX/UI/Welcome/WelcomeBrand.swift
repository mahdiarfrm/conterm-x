import AppKit
import SwiftUI

/// The Conterm X wordmark at a given height: the script filled with `style`,
/// the warm cream on a dark page, ink on a light one, and the X in graphite
/// glass. All images share a canvas; scripts/wordmark.swift draws them.
struct WelcomeWordmark: View {
    let style: AnyShapeStyle
    let height: CGFloat

    static let image = load("text-logo", template: true)

    fileprivate static func load(_ name: String, template: Bool) -> NSImage {
        guard let url = Bundle.main.url(forResource: name, withExtension: "png"),
              let image = NSImage(contentsOf: url) else { return NSImage(size: .zero) }
        image.isTemplate = template
        return image
    }

    /// Width over height of the artwork.
    static var aspect: CGFloat {
        let size = image.size
        return size.height > 0 ? size.width / size.height : 4
    }

    var width: CGFloat { height * Self.aspect }

    var body: some View {
        ZStack {
            GlassLetter()
            Image(nsImage: Self.image)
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

/// The X. Graphite, except that now and then violet runs through the glass,
/// glows for a moment and drains away.
private struct GlassLetter: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var still
    /// 0 is graphite, 1 all violet, 2 graphite again.
    @State private var flow: CGFloat = 0

    private static let onDark = WelcomeWordmark.load("text-logo-x", template: false)
    private static let onLight = WelcomeWordmark.load("text-logo-x-ink", template: false)
    private static let lit = WelcomeWordmark.load("text-logo-x-lit", template: false)
    private static let glow = Color(red: 0.56, green: 0.20, blue: 1)

    var body: some View {
        ZStack {
            picture(scheme == .dark ? Self.onDark : Self.onLight)
            picture(Self.lit)
                .modifier(Flow(at: flow))
                .shadow(color: Self.glow.opacity(0.75), radius: 9)
                .shadow(color: Self.glow.opacity(0.45), radius: 26)
        }
        // Rare enough to be a surprise.
        .task(id: still) {
            flow = 0
            guard !still else { return }
            var wait = 0.9
            while true {
                do {
                    try await Task.sleep(for: .seconds(wait))
                    withAnimation(.easeInOut(duration: 1.5)) { flow = 1 }
                    try await Task.sleep(for: .seconds(2.1))
                    withAnimation(.easeInOut(duration: 1.9)) { flow = 2 }
                    try await Task.sleep(for: .seconds(2))
                } catch { return }
                flow = 0
                wait = .random(in: 8...16)
            }
        }
    }

    private func picture(_ image: NSImage) -> some View {
        Image(nsImage: image).resizable().interpolation(.high)
    }

    /// Lets the violet through behind a soft slanting front, then takes it
    /// away behind another. A glint rides on each.
    private struct Flow: ViewModifier, @preconcurrency Animatable {
        var at: CGFloat
        var animatableData: CGFloat {
            get { at }
            set { at = newValue }
        }
        private static let soft: CGFloat = 0.16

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
