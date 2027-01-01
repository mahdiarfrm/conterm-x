import Foundation
import Testing
@testable import ContermX

@MainActor
@Suite("Sessions closed with their last tab")
struct ClosedSessionsTests {
    private final class Ended { var ids: [String] = [] }

    private func make(life: TimeInterval = 0.05, inUse: Bool = false) -> (ClosedSessions, Ended) {
        let ended = Ended()
        return (ClosedSessions(life: life, keepsRecord: false, isInUse: { _, then in then(inUse) },
                               end: { ended.ids.append($0.id) }), ended)
    }

    private func session(_ id: String) -> ClosedSessions.Closed { .init(id: id, host: nil, shells: []) }

    private func wait(until done: () -> Bool) async throws {
        for _ in 0..<100 where !done() { try await Task.sleep(for: .milliseconds(20)) }
    }

    @Test func endsWhenItsTimeIsOver() async throws {
        let (closed, ended) = make()
        closed.keep(session("a"))
        #expect(ended.ids.isEmpty)
        try await wait { closed.closed.isEmpty }
        #expect(ended.ids == ["a"] && closed.closed.isEmpty)
    }

    @Test func oneThatWasOpenedAgainRunsOn() async throws {
        let (closed, ended) = make()
        closed.keep(session("a"))
        closed.keep(session("b"))
        closed.release("a")
        try await wait { closed.closed.isEmpty }
        try await Task.sleep(for: .milliseconds(60))
        #expect(ended.ids == ["b"])
    }

    @Test func oneAnotherDeviceShowsRunsOn() async throws {
        let (closed, ended) = make(inUse: true)
        closed.keep(session("a"))
        try await wait { closed.closed.isEmpty }
        #expect(closed.closed.isEmpty && ended.ids.isEmpty)
    }

    /// The question said that it closes there too.
    @Test func oneThatWasSharedEndsForAll() async throws {
        let (closed, ended) = make(inUse: true)
        var shared = session("a")
        shared.wasShared = true
        closed.keep(shared)
        try await wait { closed.closed.isEmpty }
        #expect(ended.ids == ["a"])
    }

    /// Closed, reopened and closed again: the first closing's time must not end it early.
    @Test func closingAgainStartsTheTimeAnew() async throws {
        let (closed, ended) = make(life: 0.4)
        closed.keep(session("a"))
        try await Task.sleep(for: .milliseconds(200))
        closed.release("a")
        closed.keep(session("a"))
        try await Task.sleep(for: .milliseconds(270))
        #expect(ended.ids.isEmpty && closed.closed.count == 1)
        try await wait { closed.closed.isEmpty }
        #expect(ended.ids == ["a"])
    }

    @Test func quittingEndsThemAtOnce() {
        let (closed, ended) = make(life: 60)
        closed.keep(session("a"))
        closed.keep(session("b"))
        closed.flush()
        #expect(ended.ids == ["a", "b"] && closed.closed.isEmpty)
    }
}
