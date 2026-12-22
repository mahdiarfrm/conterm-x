// Draws the X of the Conterm X wordmark and sets it beside the script.
//
//   swift scripts/wordmark.swift <ICONS_FINAL/script.png> <out dir> [finish]
//
// Writes, all on one canvas so they stack:
//   text-logo.png    the script alone, white, for tinting
//   text-logo-x.png  the X alone, in colour
//   wordmark.png     both, for dark pages; wordmark-ink.png for light ones
import AppKit

let args = CommandLine.arguments
let script = NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: args[1])))!.cgImage!
let out = URL(fileURLWithPath: args[2])
let finish = args.count > 3 ? args[3] : "red"

let canvas = CGSize(width: 1190, height: 380)
let scriptAt = CGRect(x: 0, y: 42, width: 912, height: 265)
let box = CGRect(x: 838, y: 14, width: 338, height: 352)

/// A serif X on a 100 x 100 square: one heavy stroke, one hairline, slab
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

func rgb(_ h: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a)
}
/// Dark at the top, lit from below: how a gel catches light.
let body: [CGColor] = switch finish {
case "blue": [rgb(0x0B3FA8), rgb(0x1E78E6), rgb(0x7CC8FF)]
case "graphite": [rgb(0x5A5F66), rgb(0x9AA0A8), rgb(0xE9EDF1)]
default: [rgb(0x9E0712), rgb(0xF5262C), rgb(0xFF8175)]
}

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

let x: CGImage = image { c in
    var t = CGAffineTransform(translationX: box.minX, y: box.minY).scaledBy(x: box.width / 100, y: box.height / 100)
    let path = letter().copy(using: &t)!
    let top = CGPoint(x: 0, y: box.maxY), bottom = CGPoint(x: 0, y: box.minY)
    c.saveGState()
    c.addPath(path); c.clip()
    c.drawLinearGradient(gradient(body, [0, 0.52, 1]), start: top, end: bottom, options: [])
    // The gloss: a pale sheet over the upper half with a curved lower edge.
    c.saveGState()
    let gloss = CGMutablePath()
    gloss.addEllipse(in: CGRect(x: box.minX - 90, y: box.midY - 8, width: box.width + 180, height: box.height))
    c.addPath(gloss); c.clip()
    c.drawLinearGradient(gradient([rgb(0xFFFFFF, 0.5), rgb(0xFFFFFF, 0.1)], [0, 1]), start: top,
                         end: CGPoint(x: 0, y: box.midY - 8), options: [])
    c.restoreGState()
    // Depth at the edge, drawn as the shadow of everything outside the letter.
    c.setShadow(offset: CGSize(width: 0, height: -3), blur: 9, color: rgb(0x000000, 0.55))
    let outside = CGMutablePath()
    outside.addRect(box.insetBy(dx: -60, dy: -60)); outside.addPath(path)
    c.addPath(outside); c.setFillColor(rgb(0)); c.fillPath(using: .evenOdd)
    c.restoreGState()
}
let word = image { $0.draw(script, in: scriptAt) }
let all = CGRect(origin: .zero, size: canvas)
let both = image { c in c.draw(x, in: all); c.draw(word, in: all) }
let ink = image { c in
    c.draw(word, in: all)
    c.setBlendMode(.sourceIn); c.setFillColor(rgb(0x1B1B1D)); c.fill(all)
    c.setBlendMode(.destinationOver); c.draw(x, in: all)
}

for (name, i) in [("text-logo.png", word), ("text-logo-x.png", x), ("wordmark.png", both), ("wordmark-ink.png", ink)] {
    try! NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name))
}
