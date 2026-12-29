@testable import CxCore
import Foundation
import Testing

/// How a connection to another machine is found to be gone.
@Suite struct PulseTests {
    /// Looks at every beat, and whenever it asks to be looked at sooner, from
    /// `now` until something is found.
    private func next(_ p: inout Pulse, _ now: inout Double, within: Double = 60) -> Pulse.Finding {
        let end = now + within
        while now < end {
            let rest = p.rest(at: now)
            now += rest < 0 ? Beat.every : min(Beat.every, Double(rest) / 1000)
            let f = p.look(at: now)
            if f != .fine { return f }
        }
        return .fine
    }

    @Test func oneThatAnswersIsAskedNowAndThen() {
        var now = 100.0, p = Pulse(at: now)
        for _ in 0..<5 {
            let asked = now
            let found = next(&p, &now)
            #expect(found == .ask)
            #expect(now - asked >= Pulse.calm && now - asked <= Pulse.calm + Beat.every)
            now += 0.2
            let wasQuiet = p.hear(at: now)
            #expect(!wasQuiet)
        }
    }

    @Test func oneThatSpeaksIsNotAsked() {
        var now = 0.0, p = Pulse(at: now), found = Set<Bool>()
        for _ in 0..<100 {
            now += 3
            p.hear(at: now)
            found.insert(p.look(at: now) == .fine)
        }
        #expect(found == [true])
    }

    @Test func typingWithoutAnAnswerAsksSoon() {
        var now = 0.0, p = Pulse(at: now)
        p.type(at: now)
        // More keys don't put it off.
        now = 0.5; p.type(at: now)
        var found = next(&p, &now)
        #expect(found == .ask && now < 1.1)
        found = next(&p, &now)
        #expect(found == .quiet && now < 3.7)
        #expect(p.isQuiet)
        found = next(&p, &now)
        #expect(found == .gone && now < 11.2)
    }

    @Test func oneThatWasOnlySlowGoesOn() {
        var now = 0.0, p = Pulse(at: now)
        p.type(at: now)
        _ = next(&p, &now)
        var found = next(&p, &now)
        #expect(found == .quiet)
        now += 1
        let wasQuiet = p.hear(at: now)
        #expect(wasQuiet, "it says that it had been quiet")
        #expect(!p.isQuiet)
        #expect(p.rest(at: now) == -1)
        found = next(&p, &now)
        #expect(found == .ask)
    }

    /// The first beat after hours asks at once, and has little patience.
    @Test func sleepIsNoticedOnWaking() {
        var now = 0.0, p = Pulse(at: now)
        var found = p.look(at: 5)
        #expect(found == .fine)
        now = 4 * 3600
        found = p.look(at: now)
        #expect(found == .ask)
        let woke = now
        found = next(&p, &now)
        #expect(found == .quiet && now - woke < 1.1)
        found = next(&p, &now)
        #expect(found == .gone && now - woke < 3.2)
    }

    /// Asleep between the question and the answer: it gets its time all the same.
    @Test func sleepWhileItIsAskedAsksAgain() {
        var now = 0.0, p = Pulse(at: now)
        p.type(at: now)
        var found = next(&p, &now)
        #expect(found == .ask)
        now += 3600
        found = p.look(at: now)
        #expect(found == .ask)
        now += 0.3
        p.hear(at: now)
        found = p.look(at: now)
        #expect(found == .fine)
    }

    /// What had arrived before the machine slept is no sign of life.
    @Test func whatCameBeforeSleepDoesNotCount() {
        var p = Pulse(at: 0)
        var found = p.look(at: 5)
        #expect(found == .fine)
        p.hear(at: 9000)
        found = p.look(at: 9000)
        #expect(found == .ask)
    }

    @Test func aBeatComesByItself() {
        let b = Beat(), began = Pulse.now
        var p = pollfd(fd: b.fd, events: Int16(POLLIN), revents: 0)
        #expect(b.fd >= 0 && poll(&p, 1, 0) == 0)
        #expect(poll(&p, 1, 9000) == 1)
        #expect(Pulse.now - began > Beat.every - 1)
        b.took()
        #expect(poll(&p, 1, 0) == 0, "one is there once")
    }

    @Test func waitingEndsInTime() {
        let began = Pulse.now
        Beat().wait(0.3)
        #expect((0.29...2).contains(Pulse.now - began))
    }

    /// A reader that nobody speaks to: it asks, says so and gives up.
    @Test func aReaderGivesUpOnSilence() throws {
        var ends: [Int32] = [0, 0]
        #expect(socketpair(AF_UNIX, SOCK_STREAM_, 0, &ends) == 0)
        defer { close(ends[0]); close(ends[1]) }
        // Asleep for an hour, as far as it can tell.
        var p = Pulse(at: Pulse.now - 3600), buffer = [UInt8](repeating: 0, count: 100), asked = 0, said: [Bool] = []
        let beat = Beat(), began = Pulse.now
        _ = write(ends[1], "x", 1)
        let first = p.receive(from: ends[0], beat, into: &buffer, ask: { asked += 1 }, quiet: { said.append($0) })
        #expect(first == 1)
        #expect(asked == 1)
        let end = p.receive(from: ends[0], beat, into: &buffer, ask: { asked += 1 }, quiet: { said.append($0) })
        #expect(end == 0)
        #expect(asked == 1 && said == [true])
        #expect((2.5...8).contains(Pulse.now - began))
    }

    @Test func aNudgeEndsAWait() {
        let nudge = Nudge(), beat = Beat(), began = Pulse.now
        Thread.detachNewThread { usleep(100_000); nudge.give(); nudge.give() }
        beat.wait(4, or: nudge)
        #expect(Pulse.now - began < 2)
    }
}
#if os(Linux)
private let SOCK_STREAM_ = Int32(SOCK_STREAM.rawValue)
#else
private let SOCK_STREAM_ = SOCK_STREAM
#endif
