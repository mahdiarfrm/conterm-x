// Draws the app icon into ICONS_FINAL, every size, and docs/assets/icon.png.
//
// Conterm's composition without its colours: four plain shapes on black, a square
// of glass over them that blurs what it covers, and the wordmark's X
// where Conterm has a tilde: one stroke white, the other violet and behind it.
//
//   swift scripts/gen-icon.swift
import AppKit
import CoreImage

/// The wordmark's X (scripts/wordmark.swift): a serif letter on a 100 x 100 square: one heavy stroke, one hairline, slab
/// feet that curve into the stems along the stems' own edges.
func strokes(hair: CGFloat) -> (heavy: CGPath, hair: CGPath) {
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

let side: CGFloat = 1024, srgb = CGColorSpace(name: CGColorSpace.sRGB)!
func gray(_ v: CGFloat, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: v, green: v, blue: v, alpha: a) }
func draw(_ size: Int = 1024, _ body: (CGContext) -> Void) -> CGImage {
    let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.interpolationQuality = .high
    body(c)
    return c.makeImage()!
}
func squircle(_ r: CGRect, _ radius: CGFloat) -> CGPath {
    return NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).cgPath
}

let all = CGRect(x: 0, y: 0, width: side, height: side)
let tile = squircle(CGRect(x: 80, y: 80, width: 864, height: 864), 196)
let pane = CGRect(x: 250, y: 250, width: 524, height: 524), glass = squircle(pane, 176)

let shapes = draw { c in
    c.setFillColor(gray(0.045)); c.fill(all)
    c.setFillColor(gray(0.30)); c.addPath(squircle(CGRect(x: 502, y: 656, width: 368, height: 226), 113)); c.fillPath()
    c.setFillColor(gray(0.20)); c.fillEllipse(in: CGRect(x: 226, y: 642, width: 146, height: 146))
    c.setFillColor(gray(0.36)); c.fillEllipse(in: CGRect(x: 152, y: 144, width: 250, height: 250))
    c.setFillColor(gray(0.26))
    c.addLines(between: [CGPoint(x: 706, y: 500), CGPoint(x: 848, y: 228), CGPoint(x: 566, y: 228)]); c.fillPath()
}
let blurred = CIContext().createCGImage(
    CIImage(cgImage: shapes).clampedToExtent().applyingGaussianBlur(sigma: 36), from: all)!

/// `letter` is the X's size and `hair` its thin stroke's width, in hundredths
/// of that; small icons get more of both. The smallest is `plain`: the X alone.
func icon(letter x: CGFloat = 372, hair: CGFloat = 11, plain: Bool = false) -> CGImage { draw { c in
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -14), blur: 34, color: gray(0, 0.42))
    c.addPath(tile); c.setFillColor(gray(0)); c.fillPath()
    c.restoreGState()
    c.addPath(tile); c.clip()
    if plain {
        c.setFillColor(gray(0.045)); c.fill(all)
    } else {
        c.draw(shapes, in: all)
        // The pane's shadow, on what lies around it and not under its glass.
        c.saveGState()
        c.addRect(all); c.addPath(glass); c.clip(using: .evenOdd)
        c.setShadow(offset: CGSize(width: 0, height: -12), blur: 60, color: gray(0, 0.85))
        c.addPath(glass); c.setFillColor(gray(0)); c.fillPath()
        c.restoreGState()
        c.saveGState()
        c.addPath(glass); c.clip()
        c.draw(blurred, in: all)
        c.setFillColor(gray(0, 0.36)); c.fill(all)
        c.restoreGState()
        c.addPath(glass); c.setStrokeColor(gray(1, 0.26)); c.setLineWidth(3); c.strokePath()
    }
    var at = CGAffineTransform(translationX: (side - x) / 2, y: (side - x) / 2).scaledBy(x: x / 100, y: x / 100)
    let (h, t) = strokes(hair: hair), heavy = h.copy(using: &at)!, thin = t.copy(using: &at)!
    func stroke(_ path: CGPath, _ body: CGColor, rim: CGColor, over: () -> Void = {}) {
        c.saveGState()
        c.addPath(path); c.clip()
        c.setFillColor(body); c.fill(all)
        c.addPath(path); c.setStrokeColor(rim); c.setLineWidth(5); c.strokePath()
        over()
        c.restoreGState()
    }
    stroke(thin, CGColor(srgbRed: 0.518, green: 0.278, blue: 1, alpha: 1), rim: CGColor(srgbRed: 0.82, green: 0.72, blue: 1, alpha: 0.6)) {
        // The white stroke's shadow, where it crosses.
        c.setShadow(offset: CGSize(width: 0, height: -5), blur: 20, color: CGColor(srgbRed: 0.07, green: 0, blue: 0.18, alpha: 0.85))
        c.addPath(heavy); c.setFillColor(gray(0)); c.fillPath()
    }
    stroke(heavy, gray(0.96), rim: gray(1))
} }

func write(_ image: CGImage, _ path: String) {
    try! NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}
let large = icon(), small = icon(letter: 440, hair: 15), tiny = icon(letter: 620, hair: 17, plain: true)
for size in [16, 32, 64, 128, 256, 512, 1024] {
    write(draw(size) { $0.draw(size == 16 ? tiny : size == 32 ? small : large, in: CGRect(x: 0, y: 0, width: size, height: size)) }, "ICONS_FINAL/\(size).png")
}
write(draw(512) { $0.draw(large, in: CGRect(x: 0, y: 0, width: 512, height: 512)) }, "docs/assets/icon.png")
