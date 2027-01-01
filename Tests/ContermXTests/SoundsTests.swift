import Foundation
import Testing
@testable import ContermX

@Suite struct SoundsTests {
    @Test func everySoundIsShortAndBeginsAndEndsInSilence() throws {
        for effect in Sounds.Effect.allCases {
            for place in 0..<effect.places {
                let sound = effect.score(at: place).render()
                #expect(sound.left.count == sound.right.count && sound.left != sound.right, "\(effect)")
                for s in [sound.left, sound.right] {
                    let peak = try #require(s.map(abs).max())
                    #expect(peak > 0.05 && peak < 0.5, "\(effect) \(peak)")
                    #expect(abs(s[0]) < 0.001 && abs(s[s.count - 1]) < 0.001, "\(effect)")
                    // A jump between two samples is heard as a click.
                    #expect(zip(s, s.dropFirst()).allSatisfy { abs($0 - $1) < 0.6 * peak }, "\(effect)")
                    // What is done all day is over at once; only news may ring.
                    let heard = Double(s.lastIndex { abs($0) > peak / 100 } ?? 0) / Score.rate
                    #expect(heard < (effect >= .disconnect ? 1.2 : 0.4), "\(effect) \(heard)")
                }
            }
        }
    }

    /// A small speaker plays little below 300 Hz.
    @Test func allCanBeHeardOnALaptop() {
        for effect in Sounds.Effect.allCases {
            #expect(effect.score().notes.contains { $0.pitch >= 290 }, "\(effect)")
        }
    }

    /// News comes all day, and new tabs too: low, and nothing that climbs a chord.
    @Test func whatComesOftenIsNoFanfare() {
        for effect in [Sounds.Effect.tabAdd, .tabRemove, .arrive, .done, .connect, .disconnect, .attention] {
            for place in 0..<effect.places {
                let struck = effect.score(at: place).notes.filter { if case .felt = $0.kind { true } else { false } }
                #expect(!struck.isEmpty && struck.allSatisfy { $0.pitch < 900 } && Set(struck.map(\.pitch)).count <= 2, "\(effect)")
            }
        }
    }

    /// Only a line in a list, a tick of some milliseconds, may be higher.
    @Test func nothingIsSharp() {
        for effect in Sounds.Effect.allCases where effect != .click && effect != .move {
            for note in (0..<effect.places).flatMap({ effect.score(at: $0).notes }) {
                let highest = if case .air(let to) = note.kind { max(note.pitch, to) } else { note.pitch }
                #expect(highest <= 1_100, "\(effect)")
            }
        }
        for effect in [Sounds.Effect.copy, .paste, .open, .close, .confirm, .toggle, .zoom, .send, .folder, .sessionsOpen, .sessionsClose, .sessionMove, .sessionSwitch] {
            #expect(effect.score().notes.allSatisfy { if case .air = $0.kind { true } else { $0.pitch < 600 } }, "\(effect)")
        }
    }

    @Test func theNextInARowIsHigherAndAsLoud() {
        let effect = Sounds.Effect.tabSwitch, notes = (0..<effect.places).map { effect.score(at: $0).notes[0] }
        #expect(zip(notes, notes.dropFirst()).allSatisfy { $0.pitch < $1.pitch })
        // One further than there are notes for has the last.
        #expect(effect.score(at: 40).notes[0].pitch == notes.last?.pitch)
        #expect(Scale.note(5) == 2 * Scale.note(0) && Scale.note(-5) * 2 == Scale.note(0))
    }

    /// Heard more often than any other: one low note, softer than that of a tab.
    @Test func goingToAPaneIsTheLightestTouch() throws {
        let notes = Sounds.Effect.paneSwitch.score(at: 4).notes, tab = Sounds.Effect.tabSwitch.score().notes[0]
        #expect(notes.count == 1 && notes[0].pitch < 300 && notes[0].gain < 0.7 * tab.gain && Sounds.Effect.paneSwitch.places == 1)
    }

    /// Heard after every `cd` and with every row: softer than going to a tab.
    @Test func whatComesAlongIsSofterThanATab() throws {
        func loud(_ e: Sounds.Effect) throws -> Float { try #require(e.score().render().left.map(abs).max()) }
        for effect in [Sounds.Effect.folder, .sessionMove] {
            #expect(try loud(effect) < 0.75 * loud(.tabSwitch) && effect.places == 1, "\(effect)")
        }
    }

    @Test func itIsTheSameEachTime() {
        #expect(Sounds.Effect.open.score().render(seed: 2).left == Sounds.Effect.open.score().render(seed: 2).left)
        #expect(Sounds.Effect.open.score().render(seed: 2).left != Sounds.Effect.open.score().render(seed: 3).left)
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
