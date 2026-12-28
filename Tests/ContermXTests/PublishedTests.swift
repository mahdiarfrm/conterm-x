import Combine
@testable import ContermX
import SwiftUI
import Testing

/// What SwiftUI reads the moment it is told of a change.
@MainActor @Suite struct PublishedTests {
    final class Model: ObservableObject {
        @ContermX.Published var isOpen = false
        @ContermX.Published var names: [String] = [] { didSet { told.append("didSet \(oldValue.count)-\(names.count)") } }
        var told: [String] = []
    }

    @Test func aChangeIsThereWhenItIsTold() {
        let m = Model()
        var seen: [Bool] = []
        let watch = m.objectWillChange.sink { seen.append(m.isOpen) }
        m.isOpen = true
        m.isOpen = false
        #expect(seen == [true, false])
        m.names.append("a")
        m.names.append("b")
        #expect(m.names == ["a", "b"])
        #expect(m.told == ["didSet 0-1", "didSet 1-2"])
        #expect(seen.count == 4)
        _ = watch
    }

    @Test func aFollowerGetsWhatThereIsAndWhatComes() {
        let m = Model()
        m.isOpen = true
        var one: [Bool] = [], two: [Bool] = []
        var watches = [m.$isOpen.sink { one.append($0) }]
        m.isOpen = false
        watches.append(m.$isOpen.sink { two.append($0); #expect(m.isOpen == $0) })
        m.isOpen = true
        #expect(one == [true, false, true])
        #expect(two == [false, true])
        #expect(watches.count == 2)
    }
}
