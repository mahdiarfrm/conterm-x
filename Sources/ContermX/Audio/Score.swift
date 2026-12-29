import Foundation

/// The notes that the app's sounds are made of: five to the octave, so that any
/// two that meet, whatever was done, go together. Only an error is out of tune.
enum Scale {
    /// 0 is the D above middle C, 5 the one an octave up.
    static func note(_ n: Int) -> Double {
        let octave = Int((Double(n) / 5).rounded(.down)), steps = [0, 2, 4, 7, 9][n - octave * 5]
        return 293.66 * pow(2, Double(octave) + Double(steps) / 12)
    }
}

/// One thing that sounds, and when in the whole.
struct Note {
    enum Kind {
        /// A small glass that is tapped. It rings, and its overtones fit no scale.
        case glass
        /// A wooden bar: one clear tone, whose overtones are gone at once.
        case wood
        /// A mallet wrapped in felt: a low, round tone that nothing rings above.
        case felt
        /// A drop: a tone that glides to another one while it dies away.
        case drop(to: Double)
        /// A breath of air, from one height to another.
        case air(to: Double)
    }
    var kind: Kind
    var pitch: Double
    /// Seconds until a third of it is left; of air, how long it is.
    var ring: Double
    var gain: Double
    var at = 0.0

    init(_ kind: Kind, _ pitch: Double, ring: Double, gain: Double, at: Double = 0) {
        // Ears are better at the high ones.
        self.kind = kind; self.pitch = pitch; self.ring = ring; self.gain = gain * pow(587 / pitch, 0.4); self.at = at
    }

    /// Overtones: how many times as high, how loud, and how long for the first's one.
    private static let glass = [(1.0, 1.0, 1.0), (1.004, 0.35, 1.0), (2.32, 0.26, 0.5), (4.25, 0.10, 0.28), (6.63, 0.04, 0.15)]
    private static let wood = [(1.0, 1.0, 1.0), (3.93, 0.20, 0.25), (9.2, 0.04, 0.10)]
    /// What is below gives it weight where a speaker plays that.
    private static let felt = [(1.0, 1.0, 1.0), (0.5, 0.40, 1.1), (2.0, 0.07, 0.35)]

    var end: Double { if case .air = kind { at + ring } else { at + ring * 6 + 0.004 } }

    func add(to mix: inout [Double], rate: Double, noise: inout Noise) {
        let from = Int(at * rate), count = min(mix.count - from, Int((end - at) * rate))
        // It begins within a millisecond or two and ends at nothing: a step in
        // either place would be a click.
        func edge(_ t: Double, _ rise: Double) -> Double {
            let last = Double(count) / rate - t
            return (t < rise ? 0.5 - 0.5 * cos(.pi * t / rise) : 1) * min(1, last / 0.004)
        }
        switch kind {
        case .glass, .wood:
            let isGlass = if case .glass = kind { true } else { false }
            let tones = (isGlass ? Self.glass : Self.wood).filter { $0.0 * pitch < 12_000 }
            // What it is struck with.
            var tap = Band(rate: rate), heard = 0.0
            for i in 0..<count {
                let t = Double(i) / rate
                var s = 0.0
                for (ratio, loud, long) in tones { s += loud * exp(-t / (ring * long)) * sin(2 * .pi * pitch * ratio * t) }
                heard = t < 0.02 ? tap.next(noise.next(), around: isGlass ? 3_800 : 1_300) * exp(-t / 0.003) : 0
                mix[from + i] += gain * (s + heard * (isGlass ? 0.5 : 0.9)) * edge(t, isGlass ? 0.0012 : 0.002)
            }
        case .felt:
            for i in 0..<count {
                let t = Double(i) / rate
                var s = 0.0
                for (ratio, loud, long) in Self.felt { s += loud * exp(-t / (ring * long)) * sin(2 * .pi * pitch * ratio * t) }
                mix[from + i] += gain * s * edge(t, 0.009)
            }
        case .drop(let to):
            var phase = 0.0
            for i in 0..<count {
                let t = Double(i) / rate
                phase += 2 * .pi * (to + (pitch - to) * exp(-t / (ring * 0.45))) / rate
                mix[from + i] += gain * exp(-t / ring) * (sin(phase) + 0.10 * sin(2 * phase)) * edge(t, 0.003)
            }
        case .air(let to):
            var band = Band(rate: rate)
            for i in 0..<count {
                let x = Double(i) / Double(max(1, count))
                let s = band.next(noise.next(), around: pitch * pow(to / pitch, x))
                mix[from + i] += gain * s * pow(sin(.pi * x), 2)
            }
        }
    }
}

/// The same each time, so that a sound can be measured.
struct Noise {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
    mutating func next() -> Double {
        state ^= state << 13; state ^= state >> 7; state ^= state << 17
        return Double(Int64(bitPattern: state)) / Double(Int64.max)
    }
}

/// Lets through what is around one pitch.
private struct Band {
    let rate: Double
    private var low = 0.0, band = 0.0
    init(rate: Double) { self.rate = rate }
    mutating func next(_ x: Double, around pitch: Double) -> Double {
        let f = 2 * sin(.pi * min(pitch, rate / 7) / rate), q = 0.7
        low += f * band
        band += f * (x - low - q * band)
        return band
    }
}

/// A sound: its notes, heard in a small room.
struct Score {
    static let rate = 48_000.0
    var notes: [Note]

    /// When the walls answer, how loud, and from which side.
    private static let walls: [(Double, Double, Double)] = [
        (0.0091, 0.20, -0.8), (0.0127, 0.18, 0.7), (0.0189, -0.14, -0.4), (0.0233, 0.13, 0.9), (0.0317, -0.10, 0.3),
        (0.0381, 0.09, -0.9), (0.0467, 0.07, 0.6), (0.0589, -0.05, -0.6), (0.0713, 0.035, 0.8), (0.0871, 0.02, -0.3),
    ]

    func render(seed: UInt64 = 1) -> (left: [Float], right: [Float]) {
        let rate = Self.rate
        var noise = Noise(seed)
        var dry = [Double](repeating: 0, count: Int((notes.map(\.end).max() ?? 0) * rate) + 1)
        for n in notes { n.add(to: &dry, rate: rate, noise: &noise) }
        let count = dry.count + Int(0.09 * rate)
        var left = dry + [Double](repeating: 0, count: count - dry.count), right = left
        // A wall gives back less of the high ones.
        var soft = dry, last = 0.0
        for i in soft.indices { last += (soft[i] - last) * 0.42; soft[i] = last }
        for (after, loud, side) in Self.walls {
            let d = Int(after * rate), l = loud * (1 - side) / 2, r = loud * (1 + side) / 2
            for i in soft.indices { left[i + d] += soft[i] * l; right[i + d] += soft[i] * r }
        }
        return (left.map(Float.init), right.map(Float.init))
    }
}
