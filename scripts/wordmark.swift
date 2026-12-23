// Draws the X of the Conterm X wordmark and sets it beside the script.
//
//   swift scripts/wordmark.swift <ICONS_FINAL/script.png> <out dir>
//
// Writes, all on one canvas so they stack:
//   text-logo.png    the script alone, white, for tinting
//   text-logo-x.png  the X alone, in graphite glass
//   text-logo-x-ink.png  a smokier one for light pages
//   text-logo-x-lit.png  its thin stroke in violet glass, to lie over either
//                    X; the app draws it in now and then
//   wordmark.png     all of it, for dark pages; wordmark-ink.png for light ones
import AppKit

let args = CommandLine.arguments
let script = NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: args[1])))!.cgImage!
let out = URL(fileURLWithPath: args[2])

let canvas = CGSize(width: 1190, height: 380)
let scriptAt = CGRect(x: 0, y: 42, width: 912, height: 265)
let box = CGRect(x: 838, y: 14, width: 338, height: 352)

/// A serif X on a 100 x 100 square: one heavy stroke, one hairline, slab
/// feet that curve into the stems along the stems' own edges.
func strokes(hair: CGFloat = 11) -> (heavy: CGPath, hair: CGPath) {
    func stroke(_ top: ClosedRange<CGFloat>, _ bottom: ClosedRange<CGFloat>) -> CGPath {
        let p = CGMutablePath()
        p.addLines(between: [CGPoint(x: top.lowerBound, y: 99), CGPoint(x: top.upperBound, y: 99),
                             CGPoint(x: bottom.upperBound, y: 1), CGPoint(x: bottom.lowerBound, y: 1)])
        p.closeSubpath()
        return p
    }
    func foot(_ slab: ClosedRange<CGFloat>, _ stem: ClosedRange<CGFloat>, lean: CGFloat, top: Bool) -> CGPath {
        let y = { (v: CGFloat) in top ? 100 - v : v }
        let depth: CGFloat = 13, s = lean * (depth - 1), near = lean * 1.6
        let p = CGMutablePath()
        p.move(to: CGPoint(x: slab.lowerBound, y: y(0)))
        p.addLine(to: CGPoint(x: slab.upperBound, y: y(0)))
        p.addLine(to: CGPoint(x: slab.upperBound, y: y(2.6)))
        p.addQuadCurve(to: CGPoint(x: stem.upperBound + s, y: y(depth)), control: CGPoint(x: stem.upperBound + near, y: y(2.6)))
        p.addLine(to: CGPoint(x: stem.lowerBound + s, y: y(depth)))
        p.addQuadCurve(to: CGPoint(x: slab.lowerBound, y: y(2.6)), control: CGPoint(x: stem.lowerBound + near, y: y(2.6)))
        p.closeSubpath()
        return p
    }
    let w = hair / 2, up = (81 - w)...(81 + w), down = (17 - w)...(17 + w)
    return (stroke(10...35, 65...90).union(foot(0...45, 10...35, lean: 0.561, top: true))
                .union(foot(55...100, 65...90, lean: -0.561, top: false)),
            stroke(up, down).union(foot(62...97, up, lean: -0.653, top: true)).union(foot(2...37, down, lean: 0.653, top: false)))
}

func rgb(_ h: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a)
}
/// What a finish is made of, from the top of the letter to its foot. Not
/// opaque: the page shows through.
struct Finish {
    let body: [CGColor], glow: CGColor, edge: CGColor
}
let graphite = Finish(body: [rgb(0x3A3E46, 0.62), rgb(0x767C87, 0.5), rgb(0xC3CAD4, 0.62)],
                      glow: rgb(0xE8EDF5, 0.5), edge: rgb(0x14161A, 0.5))
/// Smokier, to hold its own on a light page.
let smoke = Finish(body: [rgb(0x1D2025, 0.88), rgb(0x434851, 0.74), rgb(0x858D9A, 0.66)],
                   glow: rgb(0xFFFFFF, 0.32), edge: rgb(0x0B0C0E, 0.5))
func image(_ draw: (CGContext) -> Void) -> CGImage {
    let c = CGContext(data: nil, width: Int(canvas.width), height: Int(canvas.height), bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.interpolationQuality = .high
    draw(c)
    return c.makeImage()!
}
func gradient(_ colors: [CGColor], _ at: [CGFloat]) -> CGGradient {
    CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors as CFArray, locations: at)!
}

func glassX(_ f: Finish) -> CGImage {
    image { c in
        var t = CGAffineTransform(translationX: box.minX, y: box.minY).scaledBy(x: box.width / 100, y: box.height / 100)
        let (heavy, hair) = strokes(), path = heavy.union(hair).copy(using: &t)!
        let top = CGPoint(x: 0, y: box.maxY), bottom = CGPoint(x: 0, y: box.minY)
        let outside = CGMutablePath()
        outside.addRect(box.insetBy(dx: -60, dy: -60)); outside.addPath(path)
        /// Light or shade let in from the edge: the shadow of all that isn't
        /// the letter.
        func inner(_ color: CGColor, blur: CGFloat, dx: CGFloat = 0, dy: CGFloat = 0) {
            c.saveGState()
            // Cast from off the canvas, so only the shadow is drawn.
            var away = CGAffineTransform(translationX: 3000, y: 0)
            c.setShadow(offset: CGSize(width: dx - 3000, height: dy), blur: blur, color: color)
            c.addPath(outside.copy(using: &away)!); c.setFillColor(rgb(0)); c.fillPath(using: .evenOdd)
            c.restoreGState()
        }
        c.addPath(path); c.clip()
        c.drawLinearGradient(gradient(f.body, [0, 0.5, 1]), start: top, end: bottom, options: [])
        inner(f.edge, blur: 26)
        inner(f.glow, blur: 16, dx: 3, dy: 6)
        // The gloss: a pale sheet over the upper half with a curved lower edge.
        c.saveGState()
        c.addEllipse(in: CGRect(x: box.minX - 90, y: box.midY - 8, width: box.width + 180, height: box.height)); c.clip()
        c.drawLinearGradient(gradient([rgb(0xFFFFFF, 0.34), rgb(0xFFFFFF, 0.05)], [0, 1]), start: top,
                             end: CGPoint(x: 0, y: box.midY - 8), options: [])
        c.restoreGState()
        // The rim, brightest where the light comes from and where it leaves.
        c.addPath(path.copy(strokingWithWidth: 5, lineCap: .round, lineJoin: .round, miterLimit: 2)); c.clip()
        c.drawLinearGradient(gradient([rgb(0xFFFFFF, 0.95), rgb(0xFFFFFF, 0.28), rgb(0xFFFFFF, 0.2), rgb(0xFFFFFF, 0.8)], [0, 0.38, 0.62, 1]),
                             start: CGPoint(x: box.minX, y: box.maxY), end: CGPoint(x: box.maxX, y: box.minY), options: [])
    }
}
/// The thin stroke alone, one piece of violet glass that passes behind the
/// heavy one: flat, with a clean rim and the heavy stroke's shadow on it.
let lit = image { c in
    var t = CGAffineTransform(translationX: box.minX, y: box.minY).scaledBy(x: box.width / 100, y: box.height / 100)
    let (h, thin) = strokes(), heavy = h.copy(using: &t)!, hair = thin.copy(using: &t)!
    c.addPath(hair.subtracting(heavy)); c.clip()
    c.setFillColor(rgb(0x8447FF)); c.fill(box)
    c.addPath(hair); c.setStrokeColor(rgb(0xD2B8FF, 0.6)); c.setLineWidth(5); c.strokePath()
    c.setShadow(offset: CGSize(width: 0, height: -4), blur: 18, color: rgb(0x12002E, 0.85))
    c.addPath(heavy); c.setFillColor(rgb(0)); c.fillPath()
}
let x = glassX(graphite), dark = glassX(smoke)
let word = image { $0.draw(script, in: scriptAt) }
let all = CGRect(origin: .zero, size: canvas)
let both = image { c in c.draw(x, in: all); c.draw(lit, in: all); c.draw(word, in: all) }
let ink = image { c in
    c.draw(word, in: all)
    c.setBlendMode(.sourceIn); c.setFillColor(rgb(0x1B1B1D)); c.fill(all)
    c.setBlendMode(.destinationOver); c.draw(lit, in: all); c.draw(dark, in: all)
}

for (name, i) in [("text-logo.png", word), ("text-logo-x.png", x), ("text-logo-x-ink.png", dark), ("text-logo-x-lit.png", lit), ("wordmark.png", both), ("wordmark-ink.png", ink)] {
    try! NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name))
}
