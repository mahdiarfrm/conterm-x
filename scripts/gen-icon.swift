// Draws the app icon into ICONS_FINAL, every size, docs/assets/icon.png and the
// site's banner.
//
// Conterm's composition in one colour: four plain shapes on black, a square
// of glass over them that blurs what it covers, and the wordmark's X, too big
// for the glass, where Conterm has a tilde. The disc is the wordmark's violet.
//
//   swift scripts/gen-icon.swift
import AppKit
import CoreImage

/// The wordmark's X (scripts/wordmark.swift): a serif letter on a 100 x 100 square: one heavy stroke, one hairline, slab
/// feet that curve into the stems along the stems' own edges.
func letter() -> CGPath {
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
    let heavy = stroke(10...35, 65...90), hair = stroke(77...85, 13...21)
    return heavy.union(hair)
        .union(foot(0...45, 10...35, lean: 0.561, top: true)).union(foot(55...100, 65...90, lean: -0.561, top: false))
        .union(foot(62...97, 77...85, lean: -0.653, top: true)).union(foot(2...37, 13...21, lean: 0.653, top: false))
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
let pane = CGRect(x: 238, y: 262, width: 524, height: 524), glass = squircle(pane, 176)

let shapes = draw { c in
    c.setFillColor(gray(0.045)); c.fill(all)
    c.setFillColor(gray(0.30)); c.addPath(squircle(CGRect(x: 502, y: 656, width: 368, height: 226), 113)); c.fillPath()
    c.setFillColor(gray(0.20)); c.fillEllipse(in: CGRect(x: 226, y: 642, width: 146, height: 146))
    c.setFillColor(CGColor(srgbRed: 0.545, green: 0.27, blue: 1, alpha: 1)); c.fillEllipse(in: CGRect(x: 152, y: 144, width: 250, height: 250))
    c.setFillColor(gray(0.26))
    c.addLines(between: [CGPoint(x: 706, y: 500), CGPoint(x: 848, y: 228), CGPoint(x: 566, y: 228)]); c.fillPath()
}
let blurred = CIContext().createCGImage(
    CIImage(cgImage: shapes).clampedToExtent().applyingGaussianBlur(sigma: 36), from: all)!

let icon = draw { c in
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -14), blur: 34, color: gray(0, 0.42))
    c.addPath(tile); c.setFillColor(gray(0)); c.fillPath()
    c.restoreGState()
    c.addPath(tile); c.clip()
    c.draw(shapes, in: all)
    c.saveGState()
    c.addPath(glass); c.clip()
    c.draw(blurred, in: all)
    c.setFillColor(gray(0, 0.36)); c.fill(all)
    c.restoreGState()
    c.addPath(glass); c.setStrokeColor(gray(1, 0.26)); c.setLineWidth(3); c.strokePath()
    let x: CGFloat = 640
    var at = CGAffineTransform(translationX: (side - x) / 2, y: (side - x) / 2).scaledBy(x: x / 100, y: x / 100)
    c.setShadow(offset: CGSize(width: 0, height: -10), blur: 40, color: gray(0, 0.6))
    c.addPath(letter().copy(using: &at)!); c.setFillColor(gray(0.97)); c.fillPath()
}

func write(_ image: CGImage, _ path: String) {
    try! NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}
for size in [16, 32, 64, 128, 256, 512, 1024] {
    write(draw(size) { $0.draw(icon, in: CGRect(x: 0, y: 0, width: size, height: size)) }, "ICONS_FINAL/\(size).png")
}
write(draw(512) { $0.draw(icon, in: CGRect(x: 0, y: 0, width: 512, height: 512)) }, "docs/assets/icon.png")

// The picture a link to the site unfurls to.
let word = NSImage(contentsOfFile: "docs/assets/text-logo.png")!.cgImage(forProposedRect: nil, context: nil, hints: nil)!
let banner = CGContext(data: nil, width: 1200, height: 630, bitsPerComponent: 8, bytesPerRow: 0, space: srgb,
                       bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
banner.interpolationQuality = .high
banner.setFillColor(gray(0.13)); banner.fill(CGRect(x: 0, y: 0, width: 1200, height: 630))
banner.draw(icon, in: CGRect(x: 450, y: 270, width: 300, height: 300))
let wide: CGFloat = 480, high = wide * CGFloat(word.height) / CGFloat(word.width)
banner.draw(word, in: CGRect(x: 600 - wide / 2, y: 165 - high / 2, width: wide, height: high))
write(banner.makeImage()!, "docs/assets/banner.png")
