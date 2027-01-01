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
