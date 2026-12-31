import CoreGraphics
import Foundation

// The moving dots, without a view: the Mac app uses this file as it is.
// `advance` once a frame, then draw what `dots` returns.

/// Every dot follows on a spring of its own, so a change of form can come at
/// any moment. Time only ever adds up; nothing starts over.
final class Swarm {
    enum Form: Equatable, Sendable {
        case sphere
        /// Taken apart and put together, again and again; there; given up on.
        case connecting, connected, lost
        var isLetter: Bool { self != .sphere }
    }
    /// A dot to draw. `violet` is how much of its light is violet, `relief` how
    /// far it is a ball: the letter's are, the sphere's are flat.
    struct Dot: Sendable { var x, y, radius, brightness: Double, violet = 0.0, relief = 1.0 }

    private struct Body { var form = 0.0, formSpeed = 0.0, dx = 0.0, dy = 0.0, vx = 0.0, vy = 0.0 }

    private var letter = DotLetter.small
    private var bodies: [Body] = []
    private var form: Form?
    private var side = 0.0, calm = false
    private var last: Double?
    /// Of the sphere's turning, since the last change of form, and since the
    /// letter stood after it.
    private(set) var turn = 0.0, since = 0.0, stood = 0.0
    /// Without motion, only its light comes and goes with this.
    private var calmly = 0.0
    /// 0…1, how far the letter's round is. It begins and ends as the letter.
    private(set) var round = 0.0
    /// No spring is under way; only the letter's round and the sphere go on.
    private var settled = false
    private var light = 1.0

    func advance(to now: Double, form new: Form, side: Double, finger: CGPoint?, calm: Bool) {
        self.calm = calm
        if bodies.isEmpty || side != self.side {
            self.side = side; letter = .fitting(side)
            bodies = .init(repeating: .init(form: new.isLetter ? 1 : 0), count: letter.dots.count)
            light = Self.light(new)
        }
        if form != new { form = new; since = 0; stood = 0 }
        let step = min(1.0 / 15, max(0, now - (last ?? now))); last = now
        guard step > 0 else { return }
        since += step
        light += (Self.light(new) - light) * (1 - exp(-step * 3.2))
        turn += calm ? 0 : step
        calmly += step
        go(on: step, new)
        let target = new.isLetter ? 1.0 : 0, h = step / 4
        if finger != nil || since < 2 { settled = false } else if settled { return }
        var moves = 0.0
        for i in bodies.indices {
            var b = bodies[i]; let d = letter.dots[i]
            defer { bodies[i] = b; moves = max(moves, abs(b.form - target) + abs(b.formSpeed) + abs(b.dx) + abs(b.dy) + abs(b.vx) + abs(b.vy)) }
            guard !calm else { b = .init(form: target); continue }
            let goes = since > d.delay * 0.16 + hypot(d.x, d.y) * 0.05
            for _ in 0..<4 {
                if goes { b.formSpeed += ((target - b.form) * 150 - b.formSpeed * 17) * h; b.form += b.formSpeed * h }
                var fx = -b.dx * 170 - b.vx * 13, fy = -b.dy * 170 - b.vy * 13
                if let f = finger {
                    let x = d.x + b.dx - f.x, y = d.y + b.dy - f.y, far = max(0.02, hypot(x, y))
                    if far < 0.6 { let push = pow(1 - far / 0.6, 2) * 90; fx += x / far * push; fy += y / far * push }
                }
                b.vx += fx * h; b.vy += fy * h; b.dx += b.vx * h; b.dy += b.vy * h
            }
        }
        if finger == nil, moves < 0.002 {
            settled = true
            for i in bodies.indices { bodies[i] = .init(form: target) }
        }
    }

    private static func light(_ f: Form) -> Double { f == .lost ? 0.5 : 1 }

    /// In seconds, and how much of it the letter stands for at first.
    static let period = 4.4, stand = 0.13

    private func go(on step: Double, _ form: Form) {
        guard !calm, form != .connected, form != .lost else {
            // What is in the air is put together, soon, and stays so.
            if !calm, round > Self.stand { round += step / Self.period * 2.6 } else { round = 0 }
            if round >= 1 { round = 0 }
            if round == 0 { stood += step }
            return
        }
        round = (round + step / Self.period).truncatingRemainder(dividingBy: 1)
    }

    private static func smooth(_ x: Double) -> Double { let t = min(1, max(0, x)); return t * t * (3 - 2 * t) }

    /// 0…1, without the order there is from one dot to the next.
    private static func noise(_ x: Double, _ n: Double) -> Double { let s = sin((x + n) * 127.1) * 43758.5453; return s - s.rounded(.down) }

    /// How far round it has turned, in radians: slowly at first and in the end.
    static func turned(_ round: Double) -> Double {
        let t = min(1, max(0, (round - stand) / (1 - stand)))
        return t * t * t * (t * (t * 6 - 15) + 10) * 3 * 2 * .pi
    }
    /// How far a dot has left the letter. The ends of the strokes go first, and
    /// are the last to be back.
    static func loose(_ d: DotLetter.Dot, _ round: Double) -> Double {
        let late = (1 - min(1, hypot(d.x, d.y) / 1.3)) * 0.05 + d.delay * 0.03
        return smooth((round - 0.36 - late) / 0.18) * (1 - smooth((round - 0.62 - 0.08 + late) / 0.2))
    }

    /// A dot of the letter as it turns about its upright middle, -1…1 across, and
    /// 0…1 from the far side to the near. `loose`, it circles in a cloud.
    static func place(_ d: DotLetter.Dot, turned: Double, loose: Double) -> (x: Double, y: Double, near: Double) {
        let far = abs(d.x) + (0.32 + 0.76 * noise(d.delay, 1).squareRoot() - abs(d.x)) * loose
        let angle = (d.x < 0 ? Double.pi : 0) + turned + (noise(d.delay, 2) - 0.5) * 5.2 * loose
        let across = far * cos(angle), deep = far * sin(angle)
        // The nearer to its middle, the higher the cloud.
        let up = d.y + ((noise(d.delay, 3) - 0.5) * 2 * (1.35 - far) * 0.8 - d.y) * loose
        // The cloud is seen from a little above, the letter from the front.
        let tilt = 0.36 * loose, eye = 1 / (1 - 0.2 * (deep * cos(tilt) - up * sin(tilt)))
        return (across * eye, (up * cos(tilt) + deep * sin(tilt)) * eye, (deep + 1.25) / 2.5)
    }

    /// The dots as they are now, around `o`. Given a `landing`, those of a
    /// letter that has connected fly there and are gone.
    func dots(around o: CGPoint, landing: [CGPoint] = []) -> [Dot] {
        let half = side / 2, isRound = side > 40
        let sphere = DotCube.dots(at: turn, round: isRound)
        let ball = half * (isRound ? 0.075 : 0.13), reach = half - ball
        let flies = form == .connected && !landing.isEmpty && !calm
        let turned = Self.turned(round), sheen = round / Self.stand * 0.9 - 0.2
        // Seen from the front nothing of the letter is nearer than the rest.
        let edge = abs(sin(turned)) + (1 - abs(sin(turned))) * Self.smooth((round - 0.36) / 0.1) * (1 - Self.smooth((round - 0.8) / 0.12))
        let breath = calm && form == .connecting ? 0.78 + 0.22 * sin(calmly * 2) : 1
        var all: [Dot] = []; all.reserveCapacity(bodies.count)
        for (i, d) in letter.dots.enumerated() {
            let b = bodies[i], s = sphere[d.piece], m = b.form
            if m == 0, !d.leads { continue }
            let away = Self.loose(d, round), at = Self.place(d, turned: turned, loose: away)
            // Light runs over the letter as it stands, and once outwards when it has
            // been put together for good.
            let along = (d.x - d.y + 2) / 4 - sheen, ring = hypot(d.x, d.y) - stood * 2.8 + 0.25
            let shine = calm ? 0 : form == .connected ? 0.5 * exp(-ring * ring * 14) : 0.26 * exp(-along * along * 40)
            let lx = at.x * half * 0.96, ly = at.y * half * 0.96
            // Near and far count for more the more it is a cloud.
            let depth = 1 - (1 - at.near) * (0.35 + 0.5 * away) * edge
            let lr = letter.radius * half * (0.98 - 0.3 * away + 0.2 * shine) * (0.75 + 0.25 * depth)
            var x = o.x + s.x * reach * (1 - m) + lx * m + b.dx * half, y = o.y - s.y * reach * (1 - m) + ly * m + b.dy * half
            let k = min(1, max(0, m))
            var r = ball * (0.5 + 0.5 * s.near) * (1 - k) + lr * k
            var shown = ((0.18 + 0.77 * s.near) * (1 - k) + min(1, (0.8 + shine) * depth) * k) * light * breath
            // In the sphere one dot stands for all of its piece.
            if !d.leads { shown *= min(1, k * 5) }
            if flies {
                let p = min(1, max(0, (since - 0.2 - d.delay * 0.16) / 0.42)), e = p * p * (3 - 2 * p), to = landing[i % landing.count]
                x += (to.x - x) * e; y += (to.y - y) * e - sin(e * .pi) * side * 0.12
                r += (1.6 - r) * e; shown *= 1 - pow(p, 4)
            }
            guard shown > 0.03, r > 0.1 else { continue }
            all.append(.init(x: x, y: y, radius: r, brightness: min(1, shown), relief: k))
        }
        return all
    }
}

/// The X of the wordmark as dots, in rows whose ends follow its outline, so
/// that the serifs can be read at any size.
struct DotLetter {
    struct Dot {
        /// -1…1 across the letter.
        let x, y: Double
        /// In the thin stroke, where the heavy one doesn't cross it.
        let isThin: Bool
        /// One of the sphere's pieces, which this dot is part of there.
        var piece = 0
        /// Whether it is the one drawn for its piece.
        var leads = false
        /// 0…1, how late it follows the others.
        let delay: Double
    }
    let dots: [Dot]
    /// Of a dot at its largest, in the same unit.
    let radius: Double

    static let large = DotLetter(rows: 29, pitch: 31), medium = DotLetter(rows: 20, pitch: 45)
    static let small = DotLetter(rows: 13, pitch: 66), tiny = DotLetter(rows: 8, pitch: 112)
    static func fitting(_ size: Double) -> DotLetter { size >= 110 ? large : size >= 56 ? medium : size >= 20 ? small : tiny }

    private init(rows: Int, pitch: Double) {
        // The first and last rows run through the middle of the serifs.
        let top = 141.0, bottom = 883.0, r = pitch * 0.42
        var all: [Dot] = []
        for row in 0..<rows {
            let y = top + (bottom - top) * Double(row) / Double(rows - 1)
            for (from, to) in Self.spans(at: y) {
                let room = max(0, to - from - 2 * r), n = Int(room / pitch + (rows > 15 ? 0.5 : 0.18)) + 1
                for i in 0..<n {
                    let x = n == 1 ? (from + to) / 2 : from + r + room * Double(i) / Double(n - 1)
                    let p = CGPoint(x: x, y: y)
                    let noise = (Double(all.count) * 0.618034).truncatingRemainder(dividingBy: 1)
                    all.append(.init(x: (x - 512) / 400, y: (y - 512) / 400, isThin: Self.thin.contains(p) && !Self.heavy.contains(p), delay: noise))
                }
            }
        }
        // Neighbours in the letter stay together in the sphere.
        let places = DotCube.dots(at: 0, round: true), share = Double(all.count) / Double(places.count)
        let order = all.indices.sorted { atan2(all[$0].y, all[$0].x) < atan2(all[$1].y, all[$1].x) }
        let pieces = places.indices.sorted { atan2(-places[$0].y, places[$0].x) < atan2(-places[$1].y, places[$1].x) }
        var led = Set<Int>()
        for (n, i) in order.enumerated() {
            let piece = pieces[min(places.count - 1, Int(Double(n) / share))]
            all[i].piece = piece; all[i].leads = led.insert(piece).inserted
        }
        dots = all; radius = r / 400
    }

    /// Where a line across meets the letter.
    private static func spans(at y: Double) -> [(Double, Double)] {
        var found: [(Double, Double)] = [], from: Double?
        for x in stride(from: 100.0, through: 924, by: 2) {
            let p = CGPoint(x: x, y: y), inside = heavy.contains(p) || thin.contains(p)
            if inside, from == nil { from = x }
            if !inside, let f = from { found.append((f, x - 2)); from = nil }
        }
        return found
    }

    // As in the icon, whose side is 1024.
    nonisolated(unsafe) private static let heavy: CGPath = {
        let p = CGMutablePath()
        p.move(to: .init(x: 122, y: 122)); p.addLine(to: .init(x: 472, y: 122)); p.addLine(to: .init(x: 472, y: 158))
        p.addCurve(to: .init(x: 418, y: 215), control1: .init(x: 428, y: 163), control2: .init(x: 402, y: 180))
        p.addLine(to: .init(x: 748, y: 795))
        p.addCurve(to: .init(x: 902, y: 864), control1: .init(x: 780, y: 846), control2: .init(x: 822, y: 862))
        p.addLine(to: .init(x: 902, y: 902)); p.addLine(to: .init(x: 552, y: 902)); p.addLine(to: .init(x: 552, y: 866))
        p.addCurve(to: .init(x: 600, y: 800), control1: .init(x: 604, y: 860), control2: .init(x: 622, y: 840))
        p.addLine(to: .init(x: 275, y: 225))
        p.addCurve(to: .init(x: 122, y: 160), control1: .init(x: 243, y: 178), control2: .init(x: 200, y: 163))
        p.closeSubpath()
        return p
    }()
    nonisolated(unsafe) private static let thin: CGPath = {
        let p = CGMutablePath()
        p.move(to: .init(x: 608, y: 122)); p.addLine(to: .init(x: 878, y: 122)); p.addLine(to: .init(x: 878, y: 160))
        p.addCurve(to: .init(x: 745, y: 218), control1: .init(x: 812, y: 164), control2: .init(x: 775, y: 176))
        p.addLine(to: .init(x: 352, y: 800))
        p.addCurve(to: .init(x: 410, y: 866), control1: .init(x: 322, y: 844), control2: .init(x: 350, y: 860))
        p.addLine(to: .init(x: 410, y: 902)); p.addLine(to: .init(x: 138, y: 902)); p.addLine(to: .init(x: 138, y: 866))
        p.addCurve(to: .init(x: 270, y: 792), control1: .init(x: 200, y: 862), control2: .init(x: 236, y: 840))
        p.addLine(to: .init(x: 658, y: 222))
        p.addCurve(to: .init(x: 608, y: 160), control1: .init(x: 684, y: 182), control2: .init(x: 662, y: 164))
        p.closeSubpath()
        return p
    }()
}

/// Where the sphere's dots are at a moment: the 26 outer pieces of a cube,
/// pushed out onto a sphere, whose layers turn like a Rubik's cube. Small, it
/// falls into a line for a moment and gathers again.
enum DotCube {
    struct Dot: Sendable {
        /// -1…1 across the mark, and 0…1 from the far side to the near.
        var x, y, near: Double
    }

    /// One layer of the cube, turned a quarter.
    private struct Turn { let axis: Int, layer: Int, way: Double }
    private static let turns = [Turn(axis: 1, layer: 1, way: 1), Turn(axis: 0, layer: 1, way: -1),
                                Turn(axis: 2, layer: 1, way: 1), Turn(axis: 1, layer: -1, way: -1),
                                Turn(axis: 0, layer: -1, way: 1)]
    private static let turn = 0.5, rest = 0.14, gather = 0.6, hold = 0.9
    static var turning: Double { Double(turns.count) * (turn + rest) }
    static var period: Double { turning + 2 * gather + hold }
    /// The dots of the line; the sphere's fall together into them.
    static let line = 5

    private static let pieces: [SIMD3<Double>] = {
        let r = [-1.0, 0, 1]
        return r.flatMap { x in r.flatMap { y in r.map { SIMD3(x, y, $0) } } }.filter { $0 != .zero }
    }()

    static func dots(at t: Double, round: Bool = false) -> [Dot] {
        let period = round ? turning : period, time = t.truncatingRemainder(dividingBy: period)
        // Which places the pieces have reached, and the turn under way.
        var cube = pieces, live: (Turn, Double)?
        for (i, t) in turns.enumerated() {
            let begun = time - Double(i) * (turn + rest)
            if begun >= turn { cube = cube.map { on($0, t) ? spun($0, t.axis, t.way * .pi / 2).rounded(.toNearestOrAwayFromZero) : $0 } }
            else if begun > 0 { live = (t, ease(begun / turn)) }
        }
        // The whole of it turns once a period, seen from a little above.
        let view = 2 * Double.pi * time / period
        let sphere = cube.map { piece -> Dot in
            var p = piece / (piece * piece).sum().squareRoot()
            if let (t, done) = live, on(piece, t) { p = spun(p, t.axis, t.way * done * .pi / 2) }
            p = spun(spun(p, 1, view), 0, 0.5)
            return Dot(x: p.x, y: p.y, near: (p.z + 1) / 2)
        }
        let since = time - turning
        guard since > 0 else { return sphere }
        let lined = since < gather ? ease(since / gather) : ease(min(1, (period - time) / gather))
        // Left to right as they stand, so none cross.
        let order = sphere.indices.sorted { sphere[$0].x < sphere[$1].x }
        var dots = sphere
        for (place, i) in order.enumerated() {
            let slot = Double(place * line / order.count), x = slot / Double(line - 1) * 2 - 1
            // One ripple runs along the line while it holds.
            let along = (since - gather) / hold * 1.6 - 0.3 - slot / Double(line - 1)
            let y = abs(along) < 0.3 ? 0.42 * pow(cos(along / 0.3 * .pi / 2), 2) : 0
            let from = sphere[i]
            dots[i] = Dot(x: from.x + (x - from.x) * lined, y: from.y + (y - from.y) * lined,
                          near: from.near + (0.95 - from.near) * lined)
        }
        return dots
    }

    private static func on(_ p: SIMD3<Double>, _ t: Turn) -> Bool { Int(p[t.axis].rounded()) == t.layer }

    private static func spun(_ p: SIMD3<Double>, _ axis: Int, _ angle: Double) -> SIMD3<Double> {
        let a = (axis + 1) % 3, b = (axis + 2) % 3, s = sin(angle), c = cos(angle)
        var q = p
        q[a] = p[a] * c - p[b] * s
        q[b] = p[a] * s + p[b] * c
        return q
    }

    private static func ease(_ t: Double) -> Double { t < 0.5 ? 4 * t * t * t : 1 - pow(2 - 2 * t, 3) / 2 }
}

/// A dot as a small ball: lit from the upper left, with a highlight, and darker
/// towards the edge that is turned away.
enum DotBall {
    /// The shading takes light away at the edge; a little more size gives it back.
    static let swell = 1.12

    /// `ink` is its colour in the light, in red, green and blue from 0 to 1.
    static func image(_ ink: SIMD3<Double>, side: Int = 64) -> CGImage? {
        let light = unit(SIMD3(-0.46, 0.56, 0.69)), half = unit(light + SIMD3(0, 0, 1))
        // On a few pixels full shading only reads as a dimmer dot.
        let dimmest = side <= 14 ? 0.52 : 0.24
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        for row in 0..<side {
            for column in 0..<side {
                let x = (Double(column) + 0.5) / Double(side) * 2 - 1, y = 1 - (Double(row) + 0.5) / Double(side) * 2
                let far = (x * x + y * y).squareRoot(), covered = min(1, max(0, (1 - far) * Double(side) / 2 + 0.5))
                guard covered > 0 else { continue }
                let n = SIMD3(x, y, max(0, 1 - far * far).squareRoot())
                let shade = dimmest + (1.06 - dimmest) * max(0, (n * light).sum()), shine = 0.6 * pow(max(0, (n * half).sum()), 26)
                for i in 0..<3 { pixels[(row * side + column) * 4 + i] = UInt8(min(1, ink[i] * shade + shine) * covered * 255) }
                pixels[(row * side + column) * 4 + 3] = UInt8(covered * 255)
            }
        }
        return CGDataProvider(data: Data(pixels) as CFData).flatMap {
            CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: .init(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue), provider: $0, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        }
    }

    private static func unit(_ v: SIMD3<Double>) -> SIMD3<Double> { v / (v * v).sum().squareRoot() }
}
