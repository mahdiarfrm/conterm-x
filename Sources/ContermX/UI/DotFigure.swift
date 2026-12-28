import Foundation

/// The figures dots make for something that runs, one for each sort of work, so
/// what goes on is told by how it moves. Only the geometry; `DotMotion` draws it.
enum DotFigure: String, CaseIterable {
    /// An agent at work: a sphere whose layers turn like a Rubik's cube.
    case sphere
    /// A command that runs: two strands that wind around each other.
    case helix
    /// A search: an arm that sweeps over rings and leaves a glow behind.
    case radar
    /// Something loads: rings that run outward over a grid.
    case ripple
    /// Something is put together: tiles that move up into the gap.
    case tiles
    /// To another machine and back: a comet on a lying eight.
    case loop
    /// Something comes down: drops that fall in columns.
    case rain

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
        case .helix: 2.4
        case .radar: 2
        case .ripple: 1.8
        case .tiles: 3.2
        case .loop: 2.2
        case .rain: 1.6
        }
    }

    /// `t`: 0…1 through the period. Those in front come last.
    func spots(at t: Double) -> [Spot] {
        switch self {
        case .sphere: Self.sphere(t)
        case .helix: Self.helix(t)
        case .radar: Self.radar(t)
        case .ripple: Self.ripple(t)
        case .tiles: Self.tiles(t)
        case .loop: Self.loop(t)
        case .rain: Self.rain(t)
        }
    }

    private static let dim = 0.16

    private static func sphere(_ t: Double) -> [Spot] {
        DotCube.dots(at: t * DotCube.period).sorted { $0.near < $1.near }.map {
            Spot(x: $0.x, y: $0.y, size: 0.13 * (0.5 + 0.5 * $0.near), light: 0.18 + 0.77 * $0.near)
        }
    }

    private static func helix(_ t: Double) -> [Spot] {
        let steps = 7
        var strands: [(near: Double, spot: Spot)] = []
        for i in 0..<steps {
            for strand in [0, Double.pi] {
                let angle = 2 * Double.pi * t + Double(i) * 0.8 + strand, near = (cos(angle) + 1) / 2
                strands.append((near, Spot(x: Double(i) / Double(steps - 1) * 2 - 1, y: 0.7 * sin(angle),
                                           size: 0.08 + 0.07 * near, light: 0.22 + 0.75 * near)))
            }
        }
        return strands.sorted { $0.near < $1.near }.map(\.spot)
    }

    private static func radar(_ t: Double) -> [Spot] {
        [Spot(x: 0, y: 0, size: 0.13, light: 0.95)] + [(6, 0.5), (12, 1.0)].flatMap { count, reach in
            (0..<count).map { i in
                let at = Double(i) / Double(count), behind = fraction(t - at)
                let glow = pow(1 - behind, 2.4)
                return Spot(x: reach * sin(at * 2 * .pi), y: reach * cos(at * 2 * .pi), size: 0.09 + 0.05 * glow, light: dim + 0.8 * glow)
            }
        }
    }

    private static func ripple(_ t: Double) -> [Spot] {
        (0..<25).map { i in
            let x = Double(i % 5 - 2) / 2, y = Double(i / 5 - 2) / 2
            let crest = pow((1 + cos(2 * .pi * (t - hypot(x, y) * 0.6))) / 2, 2)
            return Spot(x: x, y: y, size: 0.08 + 0.09 * crest, light: dim + 0.8 * crest)
        }
    }

    /// Seven tiles on the eight places around the middle. Each in turn moves on
    /// into the gap, until the gap has been all the way round.
    private static func tiles(_ t: Double) -> [Spot] {
        let ring = [(-1, 1), (0, 1), (1, 1), (1, 0), (1, -1), (0, -1), (-1, -1), (-1, 0)].map { (Double($0) * 0.95, Double($1) * 0.95) }
        let step = min(7, Int(t * 8)), part = t * 8 - Double(step)
        // It rests a moment between two.
        let p = min(1, part / 0.7), moved = p * p * (3 - 2 * p)
        let gap = (8 - step) % 8, moving = (gap + 7) % 8
        let still = ring.indices.filter { $0 != gap && $0 != moving }.map { Spot(x: ring[$0].0, y: ring[$0].1, size: 0.25, light: 0.45, isSquare: true) }
        let from = ring[moving], to = ring[gap]
        return still + [Spot(x: from.0 + (to.0 - from.0) * moved, y: from.1 + (to.1 - from.1) * moved,
                             size: 0.25, light: 0.45 + 0.5 * sin(.pi * p), isSquare: true)]
    }

    private static func loop(_ t: Double) -> [Spot] {
        func place(_ a: Double) -> (Double, Double) { (sin(2 * .pi * a), 0.55 * sin(4 * .pi * a)) }
        let path = (0..<16).map { let (x, y) = place(Double($0) / 16); return Spot(x: x, y: y, size: 0.06, light: dim) }
        let tail = 9
        return path + (0..<tail).reversed().map { i in
            let (x, y) = place(fraction(t - Double(i) * 0.022)), near = 1 - Double(i) / Double(tail)
            return Spot(x: x, y: y, size: 0.05 + 0.11 * near, light: 0.95 * near)
        }
    }

    private static func rain(_ t: Double) -> [Spot] {
        // Uneven, so no two columns fall in step.
        [0, 0.55, 0.2, 0.75, 0.4].enumerated().flatMap { column, late in
            (0..<5).map { row in
                let behind = fraction(t + late - Double(row) / 5), glow = pow(max(0, 1 - behind * 1.6), 1.5)
                return Spot(x: Double(column - 2) / 2, y: 1 - Double(row) / 2, size: 0.09 + 0.06 * glow, light: dim * 0.8 + 0.84 * glow)
            }
        }
    }

    private static func fraction(_ x: Double) -> Double { x - x.rounded(.down) }
}
