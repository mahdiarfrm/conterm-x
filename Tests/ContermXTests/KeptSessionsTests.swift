import CxCore
import Foundation
import Testing
@testable import ContermX

@MainActor struct KeptSessionsTests {
    @Test func holdsTheNewestAndForNoLonger() {
        var shelf = Shelf<String, Int>(most: 2, life: 10)
        let start = Date()
        #expect(shelf.put(1, "a", now: start).isEmpty && shelf.put(2, "b", now: start + 3).isEmpty)
        #expect(shelf.put(3, "c", now: start + 4) == [1])
        // Another of the same takes its place.
        #expect(shelf.put(4, "b", now: start + 5) == [2])
        #expect(shelf.all.map(\.key) == ["c", "b"])
        #expect(shelf.takeOld(now: start + 14) == [3] && shelf.takeOld(now: start + 14).isEmpty)
        #expect(shelf.take("c") == nil && shelf.take("b") == 4 && shelf.all.isEmpty)
        _ = shelf.put(5, "d")
        #expect(shelf.takeAll() == [5] && shelf.all.isEmpty)
    }

    private func session(_ id: String, live: Int = 1, updated: Double, revision: UInt64? = 1) -> Cx.SessionInfo {
        var s = Cx.SessionInfo(id: id, label: nil, title: id, cwd: nil, tabs: 1, panes: [id], open: false, updated: Date(timeIntervalSince1970: updated))
        s.live = live; s.revision = revision
        return s
    }

    @Test func hasTheSessionsAtHandThatAreGoneToNext() {
        let all = (1...6).map { session("\($0)", live: $0 == 6 ? 0 : 1, updated: Double($0)) } + [session("old", updated: 9, revision: nil)]
        #expect(RemoteHosts.likely(all, last: "1").map(\.id) == ["1", "5", "4", "3"])
        #expect(RemoteHosts.likely(all, last: nil).map(\.id) == ["5", "4", "3", "2"])
        var listed = all[0]
        #expect(RemoteHosts.isCurrent(all[0], listed))
        listed.revision = 2
        #expect(!RemoteHosts.isCurrent(all[0], listed))
        (listed.revision, listed.panes) = (1, ["1", "2"])
        #expect(!RemoteHosts.isCurrent(all[0], listed))
        #expect(!RemoteHosts.isCurrent(all[6], all[6]), "an older server doesn't number them")
    }
}

@MainActor struct EndingSessionsTests {
    private func session(_ id: String, on host: String? = nil, live: Int = 1, updated: Double = 1) -> Cx.SessionInfo {
        var s = Cx.SessionInfo(id: id, label: nil, title: id, cwd: nil, tabs: 1, panes: [id], open: false, updated: Date(timeIntervalSince1970: updated))
        (s.live, s.host) = (live, host)
        return s
    }

    @Test func goesBackToWhatWasLeftLast() {
        let all = [session("a", updated: 9), session("b"), session("dead", live: 0), session("far", on: "ts://box", updated: 20)]
        func before(_ id: String, on host: String? = nil, left: [String] = [], gone: Set<String> = []) -> String? {
            DetachedSessions.before(id, on: host, of: all, left: left, gone: gone)?.id
        }
        #expect(before("x", left: ["a", "far", "b"]) == "b")
        #expect(before("b", left: ["a", "far", "b"]) == "far")
        #expect(before("b", left: ["a", "far", "dead"]) == "far", "one without shells is not gone back to")
        #expect(before("x", left: ["a", "b"], gone: ["b"]) == "a", "nor one that is about to end")
        // None was left: nobody asked for one of another machine.
        #expect(before("x") == "a")
        #expect(before("x", on: "ts://box") == "far")
        #expect(before("x", on: "ts://other", gone: ["a", "b"]) == nil)
    }

    @Test func whatIsHeldAsOneEndsIsNotForTheNext() {
        func isForLast(_ now: Double, pressed: Double, isBehind: Bool = false, command: Bool = false) -> Bool {
            KeyRouter.isForLast(at: now, pressed: pressed, arrived: 10, isBehind: isBehind, command: command)
        }
        #expect(isForLast(10.2, pressed: 9.9) && isForLast(14, pressed: 9.9), "for as long as it is held")
        #expect(isForLast(10.2, pressed: 10.2) && !isForLast(10.6, pressed: 10.6))
        #expect(isForLast(10.9, pressed: 10.9, isBehind: true))
        #expect(!isForLast(10.2, pressed: 10.2, command: true) && isForLast(10.2, pressed: 9.9, command: true))
    }

    @Test func saysWhatEndsAndWhatComes() {
        func message(tabs: Int = 1, isElsewhere: Bool = false, unsaved: Int = 0, _ then: EndQuestion.Then) -> String {
            EndQuestion(name: "web", tabs: tabs, unsaved: unsaved, isElsewhere: isElsewhere, then: then).alert.message
        }
        #expect(message(.goesBack("api")) == "Anything running in it stops. You go back to “api”.")
        #expect(message(tabs: 3, isElsewhere: true, .isNew)
            == "Its 3 tabs close. Anything running in it stops. It closes on your other devices too. A new session takes its place.")
        #expect(message(unsaved: 1, .closes) == "Anything running in it stops. A file has changes that aren’t saved. This window closes.")
    }
}
