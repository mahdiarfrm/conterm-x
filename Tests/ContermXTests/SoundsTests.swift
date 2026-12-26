import Foundation
import Testing
@testable import ContermX

@Suite struct SoundsTests {
    @Test func everySoundIsShortAndStartsAndEndsInSilence() {
        for effect in Sounds.Effect.allCases {
            let all = Tone.variants(of: effect)
            #expect(!all.isEmpty, "\(effect)")
            for s in all {
                #expect(s.count > 1000 && Double(s.count) / Tone.rate < 0.5, "\(effect)")
                #expect(abs(s.first!) < 0.001 && abs(s.last!) < 0.01, "\(effect)")
                let peak = s.map(abs).max()!
                #expect(peak > 0.05 && peak < 0.8, "\(effect) \(peak)")
                // A jump between two samples is heard as a click.
                #expect(zip(s, s.dropFirst()).allSatisfy { abs($0 - $1) < 0.06 }, "\(effect)")
            }
        }
    }

    @Test func oneActionMakesOneSound() {
        #expect(Sounds.isHeard(.click, at: 1, after: nil))
        // Closing a tab moves the focus just after.
        #expect(!Sounds.isHeard(.tabSwitch, at: 1.05, after: (.tabRemove, 1)))
        #expect(Sounds.isHeard(.tabSwitch, at: 1.3, after: (.tabRemove, 1)))
        #expect(Sounds.isHeard(.error, at: 1.05, after: (.click, 1)))
        // A key held down.
        #expect(Sounds.isHeard(.move, at: 1.05, after: (.move, 1)))
        #expect(!Sounds.isHeard(.move, at: 1.02, after: (.move, 1)))
    }
}
