import CoreGraphics
import Foundation
import Testing
@testable import ContermX

/// The X of dots that turns, comes apart and is put together again.
@Suite struct DotLetterTests {
    /// Where the dots are at rest, and how far each may be from there at most.
    private func off(_ s: Swarm, side: Double) -> Double {
        zip(s.dots(around: .zero), DotLetter.fitting(side).dots).map { hypot($0.x - $1.x * side * 0.48, $0.y - $1.y * side * 0.48) / side }.max() ?? 1
    }
    private func run(_ s: Swarm, _ form: Swarm.Form, from: Double, for seconds: Double, side: Double, calm: Bool = false, each: (Double) -> Void = { _ in }) -> Double {
        var t = from
        while t < from + seconds { s.advance(to: t, form: form, side: side, finger: nil, calm: calm); each(t - from); t += 1.0 / 60 }
        return t
    }

    @Test(arguments: [16.0, 28, 54, 150]) func aRoundBeginsAndEndsAsTheLetter(side: Double) {
        let s = Swarm()
        var farthest = 0.0, reach = 0.0, comesNear = false
        _ = run(s, .connecting, from: 0, for: Swarm.period * 1.05, side: side) { t in
            if t < Swarm.period * 0.1 { #expect(off(s, side: side) < 0.01) }
            let all = s.dots(around: .zero)
            #expect(all.count == DotLetter.fitting(side).dots.count && all.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.brightness > 0 && $0.violet == 0 })
            farthest = max(farthest, off(s, side: side))
            reach = max(reach, all.map { max(abs($0.x), abs($0.y)) + $0.radius }.max() ?? 0)
            if t > Swarm.period { comesNear = comesNear || off(s, side: side) < 0.01 }
        }
        #expect(farthest > 0.4 && comesNear)
        // What it is drawn in has this much room around the letter.
        #expect(reach < side * 0.7)
    }

    /// Whenever the connection is there, the letter is put together soon and stands.
    @Test(arguments: [0.3, 1.2, 1.9, 2.6, 3.4, 4.3]) func whatIsInTheAirLandsSoon(after: Double) {
        let s = Swarm(), t = run(s, .connecting, from: 0, for: after, side: 54)
        var last = off(s, side: 54)
        let end = run(s, .connected, from: t, for: 1.5, side: 54) { _ in let now = off(s, side: 54); #expect(abs(now - last) < 0.45); last = now }
        #expect(off(s, side: 54) < 0.01)
        _ = run(s, .connected, from: end, for: 5, side: 54) { _ in #expect(off(s, side: 54) < 0.01) }
    }

    @Test func itStandsStillWithoutMotion() {
        let s = Swarm()
        _ = run(s, .connecting, from: 0, for: 5, side: 54, calm: true) { _ in #expect(off(s, side: 54) < 0.01) }
    }
}
