// Draws the app icon into ICONS_FINAL, every size, and docs/assets/icon.png.
//
// Conterm's four plain shapes on black, one of them the wordmark's violet, and
// over them the wordmark's X, big, as a solid piece of clear glass: what is
// behind it shows through, bent at the edges, with a soft light along them.
// The small sizes are drawings of their own, with a heavier, whiter X.
//
//   swiftc -O scripts/gen-icon.swift -o <somewhere>/gen-icon && <somewhere>/gen-icon
import AppKit; import simd
typealias V = SIMD3<Float>
let N = 2048, K = CGFloat(N) / 1024, srgb = CGColorSpace(name: CGColorSpace.sRGB)!
let violet = V(0.518, 0.278, 1)
func each(_ n: Int, _ f: @escaping (Int) -> Void) { DispatchQueue.concurrentPerform(iterations: n, execute: f) }
struct Un<T>: @unchecked Sendable { let p: UnsafeMutablePointer<T>; subscript(i: Int) -> T { get { p[i] } nonmutating set { p[i] = newValue } } }
// MARK: letter
func letter(hair: CGFloat, slab: CGFloat, heavy hw: CGFloat = 25) -> (CGPath, CGPath) {
  func stroke(_ t: ClosedRange<CGFloat>, _ b: ClosedRange<CGFloat>) -> CGPath { let p = CGMutablePath()
    p.addLines(between: [CGPoint(x: t.lowerBound, y: 99), CGPoint(x: t.upperBound, y: 99), CGPoint(x: b.upperBound, y: 1), CGPoint(x: b.lowerBound, y: 1)]); p.closeSubpath(); return p }
  func foot(_ s: ClosedRange<CGFloat>, _ m: ClosedRange<CGFloat>, lean: CGFloat, top: Bool) -> CGPath {
    let y = { (v: CGFloat) in top ? 100 - v : v }, depth = slab + 10.4, k = lean * (depth - 1), near = lean * slab * 0.62, p = CGMutablePath()
    p.move(to: CGPoint(x: s.lowerBound, y: y(0))); p.addLine(to: CGPoint(x: s.upperBound, y: y(0))); p.addLine(to: CGPoint(x: s.upperBound, y: y(slab)))
    p.addQuadCurve(to: CGPoint(x: m.upperBound + k, y: y(depth)), control: CGPoint(x: m.upperBound + near, y: y(slab)))
    p.addLine(to: CGPoint(x: m.lowerBound + k, y: y(depth)))
    p.addQuadCurve(to: CGPoint(x: s.lowerBound, y: y(slab)), control: CGPoint(x: m.lowerBound + near, y: y(slab))); p.closeSubpath(); return p }
  let w = hair / 2, up = (81 - w)...(81 + w), down = (17 - w)...(17 + w), a = 22.5 - hw/2, b = 22.5 + hw/2, c = 77.5 - hw/2, d = 77.5 + hw/2
  return (stroke(a...b, c...d).union(foot(0...45, a...b, lean: 0.561, top: true)).union(foot(55...100, c...d, lean: -0.561, top: false)),
          stroke(up, down).union(foot(62...97, up, lean: -0.653, top: true)).union(foot(2...37, down, lean: 0.653, top: false))) }
func placed(_ p: CGPath, _ x: CGFloat) -> CGPath { var t = CGAffineTransform(translationX: (1024 - x) / 2, y: (1024 - x) / 2).scaledBy(x: x / 100, y: x / 100); return p.copy(using: &t)! }
func round(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> CGPath { NSBezierPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), xRadius: r, yRadius: r).cgPath }
let tile = round(80, 80, 864, 864, 196)
// MARK: fields
func mask(_ p: CGPath) -> [Float] {
  let c = CGContext(data: nil, width: N, height: N, bitsPerComponent: 8, bytesPerRow: N, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
  c.scaleBy(x: K, y: K); c.addPath(p); c.setFillColor(gray: 1, alpha: 1); c.fillPath()
  let d = c.data!.assumingMemoryBound(to: UInt8.self); return (0..<N * N).map { Float(d[$0]) / 255 } }   // row 0 is the top
func blur<T: SIMD>(_ a: [T], _ s: Float) -> [T] where T.Scalar == Float {
  let r = max(1, Int((s * 1.0 * Float(K)).rounded())); var a = a, b = a
  func pass() { a.withUnsafeMutableBufferPointer { ap in b.withUnsafeMutableBufferPointer { bp in let x = Un(p: ap.baseAddress!), y = Un(p: bp.baseAddress!), n = N
    each(n) { j in var sum = T.zero; let k = 1 / Float(2 * r + 1); for i in -r...r { sum += x[j * n + min(max(i, 0), n - 1)] }
      for i in 0..<n { y[i * n + j] = sum * k; sum += x[j * n + min(i + r + 1, n - 1)] - x[j * n + max(i - r, 0)] } } } }; swap(&a, &b) }
  for _ in 0..<6 { pass() }; return a }   // three boxes each way, each pass turns the picture
func blur(_ a: [Float], _ s: Float) -> [Float] { blur(a.map { SIMD2($0, 0) }, s).map { $0.x } }
/// How far inside each point is, in 1024ths.
func depth(_ m: [Float]) -> [Float] {
  let big: Float = 1e9; var g = m.map { $0 > 0.5 ? big : 0 }, o = g
  for _ in 0..<2 { g.withUnsafeMutableBufferPointer { gp in o.withUnsafeMutableBufferPointer { op in let x = Un(p: gp.baseAddress!), y = Un(p: op.baseAddress!), n = N
    each(n) { j in var v = [Int](repeating: 0, count: n), z = [Float](repeating: 0, count: n + 1), k = 0; z[0] = -big; z[1] = big
      func f(_ i: Int) -> Float { x[j * n + i] }
      for q in 1..<n { var s: Float = 0
        while true { let p = v[k]; s = ((f(q) + Float(q * q)) - (f(p) + Float(p * p))) / Float(2 * (q - p)); if s <= z[k] && k > 0 { k -= 1 } else { break } }
        k += 1; v[k] = q; z[k] = s; z[k + 1] = big }
      k = 0; for q in 0..<n { while z[k + 1] < Float(q) { k += 1 }; let d = Float(q - v[k]); y[q * n + j] = d * d + f(v[k]) } } } }; swap(&g, &o) }
  return g.map { sqrt($0) / Float(K) } }
func paint(_ body: (CGContext) -> Void) -> [V] {
  let c = CGContext(data: nil, width: N, height: N, bitsPerComponent: 8, bytesPerRow: N * 4, space: srgb, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
  c.scaleBy(x: K, y: K); body(c); let d = c.data!.assumingMemoryBound(to: UInt8.self)
  return (0..<N * N).map { V(Float(d[$0 * 4]), Float(d[$0 * 4 + 1]), Float(d[$0 * 4 + 2])) / 255 } }
func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float { let t = min(max((x - a) / (b - a), 0), 1); return t * t * (3 - 2 * t) }
struct Glass { var bevel: Float = 34, thick: Float = 60, frost: Float = 5, lift: Float = 0.16, wall: Float = 0.30, tint: V? = nil, tintBy: Float = 0, soften: Float = 7, spec: Float = 1, shadow: Float = 0.55 }
/// Lays a solid of glass shaped like `p` on `under`.
func lay(_ p: CGPath, on under: [V], _ g: Glass) -> [V] {
  // Soft corners, as cut and polished glass has.
  let m = blur(mask(p), g.soften).map { smooth(0.42, 0.58, $0) }, d = depth(m)
  let b = g.bevel, dome = blur(d.map { v -> Float in let t = 1 - min(v / b, 1); return b * sqrt(max(0, 1 - t * t)) }, 2.2)
  let seen = blur(under, g.frost), dark = blur(m, 15), close = blur(m, 5)
  var out = under; let n = N, L1 = simd_normalize(V(-0.55, 0.72, 0.62)), L2 = simd_normalize(V(0.6, -0.7, 0.55)), L3 = simd_normalize(V(0.75, 0.5, 0.6)), L4 = simd_normalize(V(-0.75, -0.45, 0.55))
  out.withUnsafeMutableBufferPointer { op in let o = Un(p: op.baseAddress!)
    each(n) { y in for x in 0..<n { let i = y * n + x
      let sy = max(0, y - Int(9 * K)), sh = max(dark[sy * n + x] * 0.7, close[max(0, y - Int(3 * K)) * n + x] * 0.6) * g.shadow
      var c = under[i] * (1 - sh)
      if m[i] > 0 {
        let l = max(x - 1, 0), r = min(x + 1, n - 1), u = max(y - 1, 0), w = min(y + 1, n - 1), k = Float(K) / 2
        let gx = (dome[y * n + r] - dome[y * n + l]) * k, gy = (dome[u * n + x] - dome[w * n + x]) * k
        let nm = simd_normalize(V(-gx, -gy, 1)), side = sqrt(max(0, 1 - nm.z * nm.z)), ti = asin(min(side, 0.999)), to = asin(side / 1.5)
        let far = (dome[i] + g.thick) * tan(ti - to), dir = side > 1e-4 ? SIMD2(nm.x, nm.y) / side : .zero
        let px = min(max(Float(x) - dir.x * far * Float(K), 0), Float(n - 2)), py = min(max(Float(y) + dir.y * far * Float(K), 0), Float(n - 2))
        let ix = Int(px), iy = Int(py), fx = px - Float(ix), fy = py - Float(iy), q = iy * n + ix
        var v = (seen[q] * (1 - fx) + seen[q + 1] * fx) * (1 - fy) + (seen[q + n] * (1 - fx) + seen[q + n + 1] * fx) * fy
        if let t = g.tint { v = v * (1 - g.tintBy) + t * (g.tintBy * (0.82 + 0.5 * v.max())) }
        v = v * (1 - g.lift) + V(repeating: g.lift)
        let R = V(2 * nm.z * nm.x, 2 * nm.z * nm.y, 2 * nm.z * nm.z - 1), F = 0.04 + 0.96 * pow(1 - nm.z, 4)
        let key = smooth(0.80, 0.97, simd_dot(R, L1)), fill = smooth(0.84, 0.98, simd_dot(R, L2)), up = smooth(0.80, 0.97, simd_dot(R, L3)), low = smooth(0.84, 0.98, simd_dot(R, L4))
        // The side walls darken, then catch the light at the very edge.
        v *= 1 - g.wall * smooth(0.45, 0.95, side)
        let shine: Float = max(key * 0.44, up * 0.36) + max(fill * 0.24, low * 0.17)
        let edge: Float = F * 0.42 * (0.55 + 0.45 * abs(dir.y))
        let white: Float = min(1, 1.15 * g.spec * (shine + edge))
        v = v * (1 - white) + V(repeating: white)
        c = c * (1 - m[i]) + simd_min(v, V(repeating: 1)) * m[i] }
      o[i] = c } } }
  return out }
// MARK: pictures
let tileMask = mask(tile)
func image(_ a: [V]) -> CGImage { var d = [UInt8](repeating: 0, count: N * N * 4)
  for i in 0..<N * N { let m = tileMask[i], v = simd_clamp(a[i], V(repeating: 0), V(repeating: 1)) * m * 254 + V(repeating: m > 0 ? Float((i &* 2654435761) >> 7 & 255) / 256 : 0); d[i*4] = UInt8(v.x); d[i*4+1] = UInt8(v.y); d[i*4+2] = UInt8(v.z); d[i*4+3] = UInt8(m * 255) }
  return CGImage(width: N, height: N, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: N * 4, space: srgb, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: CGDataProvider(data: Data(d) as CFData)!, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!.lifted() }
extension CGImage { /// The shadow every Dock icon carries.
  func lifted() -> CGImage { draw(N, N) { c in c.setShadow(offset: CGSize(width: 0, height: -20), blur: 56, color: CGColor(gray: 0, alpha: 0.42)); c.draw(self, in: CGRect(x: 0, y: 0, width: N, height: N)) } } }
func draw(_ w: Int, _ h: Int, _ b: (CGContext) -> Void) -> CGImage { let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: srgb, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!; c.interpolationQuality = .high; b(c); return c.makeImage()! }
func shrink(_ i: CGImage, _ s: Int) -> CGImage { var i = i; while i.width > s * 2 { let h = i.width / 2; i = draw(h, h) { $0.draw(i, in: CGRect(x: 0, y: 0, width: h, height: h)) } }; return i.width == s ? i : draw(s, s) { $0.draw(i, in: CGRect(x: 0, y: 0, width: s, height: s)) } }
func gray(_ v: CGFloat) -> CGColor { CGColor(srgbRed: v, green: v, blue: v, alpha: 1) }
/// The four shapes; `disc` colours the lower left one.
func ground(disc: V? = nil, by k: CGFloat = 1) -> [V] { paint { c in
  c.setFillColor(gray(0.05)); c.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
  c.setFillColor(gray(0.46 * k)); c.addPath(round(520, 640, 350, 216, 108)); c.fillPath()
  c.setFillColor(gray(0.30 * k)); c.fillEllipse(in: CGRect(x: 178, y: 652, width: 190, height: 190))
  c.setFillColor(disc.map { CGColor(srgbRed: CGFloat($0.x), green: CGFloat($0.y), blue: CGFloat($0.z), alpha: 1) } ?? gray(0.54 * k)); c.fillEllipse(in: CGRect(x: 160, y: 158, width: 270, height: 270))
  c.setFillColor(gray(0.38 * k)); c.setLineJoin(.round); c.setStrokeColor(gray(0.38 * k)); c.setLineWidth(30)
  c.addLines(between: [CGPoint(x: 722, y: 470), CGPoint(x: 848, y: 200), CGPoint(x: 580, y: 200)]); c.closePath(); c.drawPath(using: .fillStroke) } }
func one(_ size: CGFloat, hair: CGFloat, slab: CGFloat, heavy: CGFloat = 25, on g: [V], _ s: Glass) -> CGImage { let (h, t) = letter(hair: hair, slab: slab, heavy: heavy); return image(lay(placed(h.union(t), size), on: g, s)) }
let clear = Glass(thick: 44, frost: 7), near = Glass(bevel: 38, thick: 40, frost: 7, lift: 0.27), soft = Glass(bevel: 40, thick: 40, lift: 0.42), solid = Glass(bevel: 46, thick: 20, lift: 0.78, shadow: 0.3)
let shapes = ground(disc: violet)
let large = one(660, hair: 13, slab: 5, on: shapes, clear)
let sizes: [Int: CGImage] = [
    64: one(690, hair: 15, slab: 6, on: shapes, near),
    32: one(720, hair: 16, slab: 7, on: ground(disc: violet, by: 0.62), soft),
    // Too small for the shapes: the X and the violet.
    16: one(740, hair: 19, slab: 9, on: paint { c in
        c.setFillColor(gray(0.05)); c.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
        c.setFillColor(CGColor(srgbRed: 0.518, green: 0.278, blue: 1, alpha: 1))
        c.fillEllipse(in: CGRect(x: 96, y: 96, width: 330, height: 330))
    }, solid),
]
func write(_ i: CGImage, _ p: String) { try! NSBitmapImageRep(cgImage: i).representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: p)) }
for size in [16, 32, 64, 128, 256, 512, 1024] { write(shrink(sizes[size] ?? large, size), "ICONS_FINAL/\(size).png") }
write(shrink(large, 512), "docs/assets/icon.png")
