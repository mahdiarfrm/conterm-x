import SwiftUI

/// The app icon reduced to one colour: the glass tile as an outline with
/// its X inside, and the four shapes it sits over — capsule, small disc,
/// large disc, triangle — solid where they show past it. A clear moat
/// stands in for the glass's edge, keeping the shapes off the tile. A
/// `Shape`, so it takes any fill and stays sharp at every size; the tile's
/// line and the X are heavier than the icon's so the mark still reads at
/// eyebrow size.
struct ContermGlyph: Shape {
    /// Stands in for an SF Symbol name where an icon is passed as a string.
    static let iconName = "conterm.glyph"

    func path(in rect: CGRect) -> Path {
        // Drawn in a 100-unit square, then fitted to `rect`.
        let tileFrame = CGRect(x: 19, y: 18, width: 62, height: 62)
        let tile = Path(roundedRect: tileFrame, cornerRadius: 20, style: .continuous)
        let bore = Path(roundedRect: tileFrame.insetBy(dx: 6, dy: 6),
                        cornerRadius: 14.5, style: .continuous)
        let moat = Path(roundedRect: tileFrame.insetBy(dx: -5, dy: -5),
                        cornerRadius: 24.5, style: .continuous)

        var behind = Path()
        behind.addRoundedRect(in: CGRect(x: 48, y: 0, width: 52, height: 31),
                              cornerSize: CGSize(width: 15.5, height: 15.5))
        behind.addEllipse(in: CGRect(x: 7, y: 8, width: 24, height: 24))
        behind.addEllipse(in: CGRect(x: 0, y: 62, width: 38, height: 38))
        behind.move(to: CGPoint(x: 77, y: 52))
        behind.addLine(to: CGPoint(x: 100, y: 94))
        behind.addLine(to: CGPoint(x: 54, y: 94))
        behind.closeSubpath()

        var mark = tile.subtracting(bore)
        mark.addPath(behind.subtracting(moat))
        mark.addPath(Self.letter(side: 32, centeredAt: CGPoint(x: tileFrame.midX, y: tileFrame.midY)))

        let side = min(rect.width, rect.height)
        let fit = CGAffineTransform(translationX: rect.midX - side / 2,
                                    y: rect.midY - side / 2)
            .scaledBy(x: side / 100, y: side / 100)
        return mark.applying(fit)
    }

    /// The wordmark's X, plain enough to read at 16 points: one heavy stroke
    /// and one light, on slab feet. `side` units square.
    private static func letter(side: CGFloat, centeredAt c: CGPoint) -> Path {
        func quad(_ x: [CGFloat], _ y: (CGFloat, CGFloat)) -> Path {
            Path { p in
                p.addLines([CGPoint(x: x[0], y: y.0), CGPoint(x: x[1], y: y.0),
                            CGPoint(x: x[2], y: y.1), CGPoint(x: x[3], y: y.1)])
                p.closeSubpath()
            }
        }
        let strokes = quad([8, 36, 92, 64], (0, 100)).union(quad([74, 87, 26, 13], (0, 100)))
        let feet = [quad([0, 45, 45, 0], (0, 9)), quad([61, 100, 100, 61], (0, 9)),
                    quad([0, 39, 39, 0], (91, 100)), quad([55, 100, 100, 55], (91, 100))]
        return feet.reduce(strokes) { $0.union($1) }
            .applying(CGAffineTransform(translationX: c.x - side / 2, y: c.y - side / 2)
                .scaledBy(x: side / 100, y: side / 100))
    }
}
