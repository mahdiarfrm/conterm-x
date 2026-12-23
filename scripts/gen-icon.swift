// Draws the app icon into ICONS_FINAL, every size, and docs/assets/icon.png.
//
// Conterm's composition without its colours: four plain shapes on black, a square
// of glass over them that blurs what it covers, and the wordmark's X
// where Conterm has a tilde, lit from below by its violet.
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

let icon = draw { c in
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -14), blur: 34, color: gray(0, 0.42))
    c.addPath(tile); c.setFillColor(gray(0)); c.fillPath()
    c.restoreGState()
    c.addPath(tile); c.clip()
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
    let x: CGFloat = 372
    var at = CGAffineTransform(translationX: (side - x) / 2, y: (side - x) / 2).scaledBy(x: x / 100, y: x / 100)
    let path = letter().copy(using: &at)!, box = path.boundingBox
    // The wordmark's violet, risen from the letter's left foot.
    let foot = CGPoint(x: box.minX, y: box.minY)
    let end = CGPoint(x: box.minX + box.width * 0.465, y: box.minY + box.height * 0.62)
    func rise(_ c: CGContext, _ colors: [CGColor], _ stops: [CGFloat]) {
        c.drawLinearGradient(CGGradient(colorsSpace: srgb, colors: colors as CFArray, locations: stops)!,
                             start: foot, end: end, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    func violet(_ r: CGFloat, _ g: CGFloat, _ a: CGFloat) -> CGColor { CGColor(srgbRed: r, green: g, blue: 1, alpha: a) }
    let light = draw { c in
        c.addPath(path); c.setFillColor(violet(0.56, 0.20, 1)); c.fillPath()
        c.setBlendMode(.destinationIn)
        rise(c, [gray(0), gray(0, 0)], [0.15, 1])
    }
    for (radius, times) in [(16.0, 1), (46.0, 2)] {
        let halo = CIContext().createCGImage(CIImage(cgImage: light).applyingGaussianBlur(sigma: radius), from: all)!
        for _ in 0..<times { c.draw(halo, in: all) }
    }
    c.addPath(path); c.clip()
    c.setFillColor(gray(0.97)); c.fill(all)
    rise(c, [violet(0.80, 0.47, 1), violet(0.62, 0.32, 0.95), violet(0.70, 0.50, 0)], [0, 0.45, 1])
    c.addPath(path); c.setStrokeColor(gray(1, 0.75)); c.setLineWidth(5); c.strokePath()
}

func write(_ image: CGImage, _ path: String) {
    try! NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
}
for size in [16, 32, 64, 128, 256, 512, 1024] {
    write(draw(size) { $0.draw(icon, in: CGRect(x: 0, y: 0, width: size, height: size)) }, "ICONS_FINAL/\(size).png")
}
write(draw(512) { $0.draw(icon, in: CGRect(x: 0, y: 0, width: 512, height: 512)) }, "docs/assets/icon.png")
