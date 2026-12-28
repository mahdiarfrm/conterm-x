import AppKit
import CoreText
import SwiftUI

/// The text of a terminal as a picture, drawn once and away from the main
/// thread. As text in a view it is laid out again whenever something around it
/// moves, which for a list of full screens is all that can be done in a frame.
@MainActor
final class ScreenPictures {
    static let shared = ScreenPictures()

    /// All that a picture depends on.
    struct Key: Hashable, Sendable {
        let pane: String, text: String
        let cols: Int
        /// Read from the top, unlike a terminal, where the last lines count.
        let isList: Bool
        let width: CGFloat, height: CGFloat, inset: CGFloat
        /// Left free above the text, as a terminal does for its pill.
        let top: CGFloat
        /// Nil for one as large as lets the whole width of the screen fit.
        let font: CGFloat?
        let family: String?
        let theme: ThemeCatalog.Theme?
        let isDark: Bool
        let scale: CGFloat
    }

    private final class Box: NSObject {
        let key: Key
        init(_ key: Key) { self.key = key }
        override var hash: Int { key.hashValue }
        override func isEqual(_ o: Any?) -> Bool { (o as? Box)?.key == key }
    }

    private let drawn = NSCache<Box, CGImage>()
    /// The last of each whole screen, to stand in at another size until that is
    /// drawn.
    private let latest = NSCache<NSString, CGImage>()

    init() {
        drawn.totalCostLimit = 96 << 20
        latest.totalCostLimit = 48 << 20
    }

    func picture(_ k: Key) -> CGImage? { drawn.object(forKey: Box(k)) }
    func standIn(_ k: Key) -> CGImage? { k.isWhole ? latest.object(forKey: k.pane as NSString) : nil }

    func draw(_ k: Key) async -> CGImage? {
        if let known = picture(k) { return known }
        guard let image = await Task.detached(priority: .userInitiated, operation: { Self.render(k) }).value else { return nil }
        let cost = image.bytesPerRow * image.height
        drawn.setObject(image, forKey: Box(k), cost: cost)
        if k.isWhole { latest.setObject(image, forKey: k.pane as NSString, cost: cost) }
        return image
    }

    /// The text alone: the ground is the view's.
    nonisolated static func render(_ k: Key) -> CGImage? {
        let w = Int((k.width * k.scale).rounded(.up)), h = Int((k.height * k.scale).rounded(.up))
        guard w > 0, h > 0, w * h < 1 << 25, let space = CGColorSpace(name: CGColorSpace.displayP3),
              let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        c.scaleBy(x: k.scale, y: k.scale)
        let grid = Grid(k), rows = max(1, Int((k.height - k.top - 2 * k.inset) / grid.line))
        let all = k.text.split(separator: "\n", omittingEmptySubsequences: false)
        let lines = k.isList ? all.prefix(rows) : all.suffix(rows)
        var environment = EnvironmentValues()
        environment.colorScheme = k.isDark ? .dark : .light

        var y = k.height - k.top - k.inset, x = k.inset
        // The colours of one line go on in the next.
        let text = ScreenText.styled(lines.joined(separator: "\n"), theme: k.theme)
        for run in text.runs {
            let front = (run.foregroundColor ?? .primary).resolve(in: environment).cgColor, back = run.backgroundColor?.resolve(in: environment).cgColor
            let font = run.inlinePresentationIntent?.contains(.stronglyEmphasized) == true ? grid.bold : grid.font
            for (i, part) in String(text[run.range].characters).split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
                if i > 0 { (x, y) = (k.inset, y - grid.line) }
                guard !part.isEmpty, x < k.width else { continue }
                let line = CTLineCreateWithAttributedString(NSAttributedString(string: String(part), attributes: [
                    .font: font, .kern: grid.kern, NSAttributedString.Key(kCTForegroundColorAttributeName as String): front]))
                let width = CTLineGetTypographicBounds(line, nil, nil, nil)
                if let back {
                    c.setFillColor(back)
                    c.fill(CGRect(x: x, y: y - grid.line, width: width, height: grid.line))
                }
                c.textPosition = CGPoint(x: x, y: y - grid.ascent)
                CTLineDraw(line, c)
                x += width
            }
        }
        return c.makeImage()
    }

    /// Where the letters go. At the terminal's own font, on whole pixels as the
    /// terminal has them, for the one to pass into the other.
    private struct Grid {
        let font: NSFont, bold: NSFont, line: CGFloat, ascent: CGFloat, kern: CGFloat

        init(_ k: Key) {
            // A character is about 0.6 as wide as the font is high.
            let size = k.font ?? max((k.width - 2 * k.inset) / (CGFloat(max(k.cols, 20)) * 0.602), 1)
            font = k.family.flatMap { NSFont(name: $0, size: size) } ?? .monospacedSystemFont(ofSize: size, weight: .regular)
            bold = k.family == nil ? .monospacedSystemFont(ofSize: size, weight: .bold) : NSFontManager.shared.convert(font, toHaveTrait: .boldFontMask)
            let high = font.ascender - font.descender + font.leading, wide = ("0" as NSString).size(withAttributes: [.font: font]).width
            let isExact = k.font != nil && k.family != nil
            line = isExact ? (high * k.scale).rounded() / k.scale : high
            kern = isExact ? (wide * k.scale).rounded() / k.scale - wide : 0
            ascent = font.ascender + font.leading / 2
        }
    }
}

extension ScreenPictures.Key {
    var isWhole: Bool { font == nil }
}
