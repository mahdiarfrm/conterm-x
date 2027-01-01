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
}
