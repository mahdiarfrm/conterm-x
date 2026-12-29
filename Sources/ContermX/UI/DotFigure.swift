import Foundation

/// The figures for something that runs, one for each sort of work, so what goes
/// on is told by how it moves: a sphere of dots for an agent, and for all else a
/// cube of blocks that does what the work does. Only the geometry; `DotMotion`
/// draws it.
enum DotFigure: String, CaseIterable {
    /// An agent at work: a sphere whose layers turn like a Rubik's cube.
    case sphere
    /// Something is put together: its blocks fly in and out.
    case build
    /// Files on their way: block by block from one cube to another.
    case handover
    /// To another machine: its layers turn, one after the other.
    case twist
    /// A search: a light goes through it, floor by floor.
    case scan
    /// Something loads: its columns rise and sink in a wave.
    case columns
    /// A command that runs: a light that finds its way through every block.
    case path
    /// Something comes down: floors that land and sink away below.
    case stack
    /// Tests: one block after the other jumps and stays lit.
    case check
    /// Something is installed: a cube opens, takes a block in and closes.
    case pack
    /// Git: a line of blocks, and others that leave it and come back.
    case branch
    /// A server that listens: rings go out from its middle.
    case ripple

    struct Spot {
        /// -1…1 across the mark, from its bottom left.
        var x, y: Double
        /// Of the mark's width.
        var size: Double
        var light: Double
        var isSquare = false
    }

    /// How long it takes to be back where it began.
    var period: Double {
        switch self {
        case .sphere: DotCube.period
        case .build: 4.4
        case .handover: 3.6
        case .twist: 4.2
        case .scan: 3
        case .columns: 2.4
        case .path: 4.5
        case .stack: 1.8
        case .check: 3.6
        case .pack: 2.6
        case .branch: 2.2
        case .ripple: 3
        }
    }

    /// `t`: 0…1 through the period. Those in front come last.
    func spots(at t: Double) -> [Spot] {
        switch self {
        case .sphere: Self.sphere(t)
        case .build: Self.build(t)
        case .handover: Self.handover(t)
        case .twist: Self.twist(t)
        case .scan: Self.scan(t)
        case .columns: Self.columns(t)
        case .path: Self.path(t)
        case .stack: Self.stack(t)
        case .check: Self.check(t)
        case .pack: Self.pack(t)
        case .branch: Self.branch(t)
        case .ripple: Self.ripple(t)
        }
    }

    // MARK: - Space

    /// A block in space: `z` towards the eye, `glow` the light of its own.
    private struct Block {
        var x, y, z: Double
        var glow = 0.0, scale = 1.0

        /// Around the upright axis.
        func turned(_ a: Double) -> Block { var b = self; b.x = x * cos(a) + z * sin(a); b.z = z * cos(a) - x * sin(a); return b }
        /// The top towards the eye.
        func tilted(_ a: Double) -> Block { var b = self; b.y = y * cos(a) - z * sin(a); b.z = y * sin(a) + z * cos(a); return b }
        /// Around the line of sight.
        func rolled(_ a: Double) -> Block { var b = self; b.x = x * cos(a) - y * sin(a); b.y = x * sin(a) + y * cos(a); return b }
    }

    /// As the eye sees them, from a little above: what is near is larger,
    /// brighter and in front.
    private static func seen(_ blocks: [Block], turned: Double, size: Double = 0.15, zoom: Double = 1) -> [Spot] {
        blocks.map { $0.turned(turned).tilted(0.5) }.sorted { $0.z < $1.z }.map { b in
            let near = min(1, max(0, (b.z + 1) / 2)), eye = 3.4, larger = zoom * (eye - 1) / (eye - b.z)
            let light = 0.1 + 0.42 * near * near + b.glow * (0.35 + 0.65 * near)
            return Spot(x: min(1, max(-1, b.x * larger)), y: min(1, max(-1, b.y * larger)),
                        size: size * zoom * (0.55 + 0.45 * near) * (1 + 0.3 * b.glow) * b.scale, light: min(1, light) * min(1, b.scale), isSquare: true)
        }
    }

    private static let round = 2 * Double.pi, apart = 0.48
    /// The places of a cube with three to a side, from the foot up.
    private static let cube: [(x: Double, y: Double, z: Double)] = (0..<27).map { i in
        let row = i / 3 % 3, floor = i / 9
        return (Double(i % 3 - 1), Double(floor - 1), Double(row - 1))
    }
    /// 0…1 with a soft start and end, over `length` from `start`.
    private static func eased(_ t: Double, from start: Double, over length: Double) -> Double {
        let p = min(1, max(0, (t - start) / length))
        return p * p * (3 - 2 * p)
    }
    private static func fraction(_ x: Double) -> Double { x - x.rounded(.down) }

    // MARK: - Figures

    private static func sphere(_ t: Double) -> [Spot] {
        DotCube.dots(at: t * DotCube.period).sorted { $0.near < $1.near }.map {
            Spot(x: $0.x, y: $0.y, size: 0.13 * (0.5 + 0.5 * $0.near), light: 0.18 + 0.77 * $0.near)
        }
    }

    /// They come one after the other, from the foot up, and go the same way.
    private static func build(_ t: Double) -> [Spot] {
        seen(cube.enumerated().map { i, p in
            let late = Double(i * 7 % 9 + i / 9 * 9) / 26 * 0.3
            let here = eased(t, from: late, over: 0.16) * (1 - eased(t, from: 0.54 + late, over: 0.16)), far = apart * (1 + 0.75 * (1 - here))
            return Block(x: p.x * far, y: p.y * far, z: p.z * far, glow: 0.12 * here + 0.6 * sin(.pi * here), scale: 0.4 + 0.6 * here)
        }, turned: 0.5 + round / 4 * t)
    }

    /// What is copied stays where it is. The copy leaves once it is whole.
    private static func handover(_ t: Double) -> [Spot] {
        let half = 0.25, off = 0.6, gone = eased(t, from: 0.84, over: 0.15)
        return seen((0..<8).flatMap { i -> [Block] in
            let x = i % 2 == 0 ? half : -half, y = i < 4 ? -half : half, z = i / 2 % 2 == 0 ? half : -half
            let p = eased(t, from: Double(i) * 0.075, over: 0.26), lift = sin(.pi * p), out = 1 + 0.9 * gone
            return [Block(x: x - off, y: y, z: z, glow: 0.22 + 0.4 * lift * (1 - p)),
                    Block(x: x * out - off + 2 * off * p, y: y * out + 0.6 * lift, z: z * out, glow: 0.45 * p + 0.55 * lift, scale: min(1, p * 5) * (1 - gone))]
        }.filter { $0.scale > 0.02 }, turned: 0.3 + 0.14 * sin(round * t), size: 0.2, zoom: 1.1)
    }

    private static func twist(_ t: Double) -> [Spot] {
        // Which axis, and which of its three layers.
        let moves: [(axis: Int, layer: Double)] = [(1, 1), (0, 1), (2, 1), (1, -1), (0, -1), (2, -1)]
        let at = t * Double(moves.count), n = min(moves.count - 1, Int(at)), turn = eased(at - Double(n), from: 0.08, over: 0.78), move = moves[n]
        return seen(cube.map { p in
            var b = Block(x: p.x * 0.45, y: p.y * 0.45, z: p.z * 0.45, glow: 0.1)
            guard [p.x, p.y, p.z][move.axis] == move.layer else { return b }
            b.glow += 0.55 * sin(.pi * turn)
            let a = .pi / 2 * turn
            return switch move.axis { case 0: b.tilted(a); case 1: b.turned(a); default: b.rolled(a) }
        }, turned: 0.5 + round / 4 * t, zoom: 1.25)
    }

    private static func scan(_ t: Double) -> [Spot] {
        let look = 1.25 * cos(round * t)
        return seen(cube.map { p in
            let lit = exp(-pow((p.y - look) * 1.9, 2)), out = 0.42 * (1 + 0.32 * lit)
            return Block(x: p.x * out, y: p.y * 0.5, z: p.z * out, glow: 0.7 * lit)
        }, turned: 0.5 + round / 4 * t, zoom: 1.22)
    }

    private static func columns(_ t: Double) -> [Spot] {
        seen(cube.map { p in
            let up = sin(round * (t - (p.x + p.z) / 6))
            return Block(x: p.x * apart, y: p.y * 0.4 + 0.24 * up, z: p.z * apart, glow: 0.7 * pow((up + 1) / 2, 2) * (p.y == 1 ? 1 : 0.35))
        }, turned: 0.62, zoom: 1.2)
    }

    /// Back and forth along each floor, and on to the next.
    private static let way: [Int] = (0..<3).flatMap { floor -> [Int] in
        let across = (0..<3).flatMap { row in (0..<3).map { row * 3 + (row % 2 == 0 ? $0 : 2 - $0) } }
        return (floor % 2 == 0 ? across : across.reversed()).map { floor * 9 + $0 }
    }
    private static func path(_ t: Double) -> [Spot] {
        seen(way.enumerated().map { n, i in
            let p = cube[i], behind = fraction(t - Double(n) / 27), glow = pow(max(0, 1 - behind * 2.4), 2)
            return Block(x: p.x * apart, y: p.y * apart, z: p.z * apart, glow: 0.95 * glow, scale: 0.8 + 0.2 * glow)
        }, turned: 0.62 + 0.3 * sin(round * t), zoom: 1.2)
    }

    /// The corners of a cube with two to a side, in the order they light up.
    private static let corners: [(x: Double, y: Double, z: Double)] = [(-1, -1, 1), (1, -1, 1), (1, -1, -1), (-1, -1, -1), (-1, 1, 1), (1, 1, 1), (1, 1, -1), (-1, 1, -1)]

    private static func check(_ t: Double) -> [Spot] {
        let out = eased(t, from: 0.86, over: 0.13)
        return seen(corners.enumerated().map { i, p in
            let since = t - 0.04 - Double(i) * 0.09, jump = since > 0 && since < 0.12 ? sin(.pi * since / 0.12) : 0
            let lit = eased(t, from: 0.04 + Double(i) * 0.09, over: 0.06) * (1 - out)
            return Block(x: p.x * 0.45, y: p.y * 0.45 + 0.26 * jump, z: p.z * 0.45, glow: 0.34 * lit + 0.5 * jump, scale: 0.74 + 0.26 * lit)
        }, turned: 0.42 + 0.12 * sin(round * t), size: 0.2, zoom: 1.16)
    }

    private static func pack(_ t: Double) -> [Spot] {
        let wide = eased(t, from: 0, over: 0.24) * (1 - eased(t, from: 0.52, over: 0.16)), shut = t > 0.6 ? sin(.pi * min(1, (t - 0.6) / 0.3)) : 0
        let down = eased(t, from: 0.14, over: 0.4), new = eased(t, from: 0.1, over: 0.12) * (1 - eased(t, from: 0.62, over: 0.1))
        let box = corners.map { Block(x: $0.x * (0.36 + 0.24 * wide), y: $0.y * (0.36 + 0.2 * wide), z: $0.z * (0.36 + 0.24 * wide), glow: 0.08 + 0.55 * shut) }
        return seen(box + (new > 0.02 ? [Block(x: 0, y: 1.05 * (1 - down), z: 0, glow: 1, scale: new)] : []), turned: 0.6 + round / 4 * eased(t, from: 0.55, over: 0.45), size: 0.21, zoom: 1.16)
    }

    private static func branch(_ t: Double) -> [Spot] {
        func along(_ k: Int, of n: Int) -> (u: Double, end: Double) { let u = fraction((Double(k) + t) / Double(n)); return (u, min(1, min(u, 1 - u) * 6)) }
        let line = (0..<5).map { k -> Block in let p = along(k, of: 5); return Block(x: -0.5, y: p.u * 2 - 1, z: 0, glow: 0.1, scale: p.end) }
        // Out to the side, along and back.
        let side = (0..<4).map { k -> Block in
            let p = along(k, of: 4), off = min(1, 1.5 * sin(.pi * p.u))
            return Block(x: -0.5 + 1.1 * off, y: (p.u * 2 - 1) * 0.94, z: 0.05, glow: 0.2 + 0.7 * off, scale: p.end)
        }
        return seen((line + side).filter { $0.scale > 0.02 }, turned: 0.2, size: 0.185)
    }

    private static func ripple(_ t: Double) -> [Spot] {
        seen((0..<25).map { i in
            let x = Double(i % 5 - 2), z = Double(i / 5 - 2), far = (x * x + z * z).squareRoot(), up = sin(round * (t - far / 4.2))
            return Block(x: x * 0.4, y: 0.2 * up * (1 - far / 5), z: z * 0.4, glow: 0.75 * pow((up + 1) / 2, 3) * (1 - far / 4), scale: 1 - far * 0.1)
        }, turned: 0.785, size: 0.17, zoom: 1.12)
    }

    private static func stack(_ t: Double) -> [Spot] {
        seen((0..<4).flatMap { floor in (0..<9).map { i -> Block in
            // The highest is still falling, the lowest leaves.
            let down = Double(floor) + t, late = Double(i * 5 % 9) / 9 * 0.35, lands = floor == 0 ? eased(t, from: late, over: 0.6) : 1
            let leaves = floor == 3 ? 1 - eased(t, from: late * 0.5, over: 0.7) : 1
            return Block(x: Double(i % 3 - 1) * 0.46, y: 0.95 - down * 0.44 + 0.5 * (1 - lands), z: Double(i / 3 - 1) * 0.46,
                         glow: floor == 0 ? 0.55 * sin(.pi * lands) + 0.1 : 0.1, scale: min(lands, leaves))
        } }.filter { $0.scale > 0.02 }, turned: 0.62, zoom: 1.15)
    }
}
