import AppKit
import SwiftUI

/// The Conterm X wordmark at a given height: the script filled with `style`,
/// the warm cream on a dark page, ink on a light one, and the X in its own
/// colour. Both images share a canvas; scripts/wordmark.swift draws them.
struct WelcomeWordmark: View {
    let style: AnyShapeStyle
    let height: CGFloat

    static let image = load("text-logo", template: true)
    private static let letter = load("text-logo-x", template: false)

    private static func load(_ name: String, template: Bool) -> NSImage {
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
            Image(nsImage: Self.letter)
                .resizable()
                .interpolation(.high)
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
