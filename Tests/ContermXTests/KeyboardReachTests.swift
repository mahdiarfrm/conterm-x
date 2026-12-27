import AppKit
import CxCore
import Testing
@testable import ContermX

@MainActor @Suite struct KeyboardReachTests {
    private func press(_ code: UInt16, _ flags: NSEvent.ModifierFlags = [], held: Bool = false) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 1, windowNumber: 0, context: nil,
                         characters: "x", charactersIgnoringModifiers: "x", isARepeat: held, keyCode: code)!
    }
    private let tab: UInt16 = 48, space: UInt16 = 49, enter: UInt16 = 36, down: UInt16 = 125, letter: UInt16 = 0

    // MARK: A question

    @Test func tabReachesEveryButtonOfAQuestion() {
        for n in 1...3 {
            let q = DropAlert(topic: "", title: "", message: "", buttons: (0..<n).map(String.init))
            for back in [false, true] {
                var at: Int?, seen: [Int] = []
                for _ in 0..<n { at = q.button(after: at, back: back); seen.append(at!) }
                #expect(Set(seen).count == n)
                #expect(q.button(after: at, back: back) == seen.first)
            }
        }
    }

    @Test func theFirstTabIsOnTheButtonThatChangesNothing() {
        let q = DropAlert(topic: "", title: "", message: "", buttons: ["End Session", "Cancel"])
        #expect(q.button(after: nil, back: false) == q.cancelIndex)
        #expect(q.button(after: nil, back: true) == 0)
    }

    // MARK: A panel

    @Test func tabGoesThroughThePanelAndBackToItsField() {
        let s = PanelStops()
        s.order = ["a", "b"]
        var seen: [String?] = []
        for _ in 0..<3 { #expect(s.key(press(tab))); seen.append(s.at) }
        #expect(seen == ["a", "b", nil])
        #expect(s.key(press(tab, .shift)) && s.at == "b")
    }

    @Test func typingAndTheArrowsGoToTheField() {
        let s = PanelStops()
        s.order = ["a"]
        for code in [letter, down] {
            s.move(back: false)
            #expect(!s.key(press(code)))
            #expect(s.at == nil && s.presses == 0)
        }
        // Nothing is marked: these are a letter and the list's.
        #expect(!s.key(press(space)) && !s.key(press(enter)))
    }

    @Test func aHeldKeyPressesNothing() {
        let s = PanelStops()
        s.order = ["a"]
        s.move(back: false)
        #expect(s.key(press(space, held: true)) && s.presses == 0)
        #expect(s.key(press(space)) && s.presses == 1)
        #expect(s.key(press(enter)) && s.presses == 2)
    }

    @Test func tabStaysInAPanelWithNothingElse() {
        let s = PanelStops()
        // Taken all the same, so that it can't go on to what is behind.
        #expect(s.key(press(tab)) && s.at == nil)
        // The system's own.
        #expect(!s.key(press(tab, .command)))
    }

    @Test func whatIsGoneIsNoLongerMarked() {
        let s = PanelStops()
        s.order = ["a", "b"]
        s.move(back: true)
        s.order = ["c", "b"]
        #expect(s.at == "b")
        s.order = ["c"]
        #expect(s.at == nil)
    }

    // MARK: VoiceOver

    @Test func aFarTabSaysAllItsCardShows() throws {
        func decode<T: Decodable>(_ s: String) throws -> T { try JSONDecoder().decode(T.self, from: Data(s.utf8)) }
        let session: Cx.SessionInfo = try decode(#"{"id":"s","title":"Terminal 1","label":"shop","tabs":1,"panes":["a","b"],"open":false,"updated":0}"#)
        let pane: Cx.PaneInfo = try decode(#"{"id":"a","pid":1,"size":{"cols":80,"rows":24,"xpix":0,"ypix":0},"attached":false,"created":0,"agent":{"tool":"claude","phase":"attention"}}"#)
        #expect(FarTab(id: UUID(), session: session, name: "Fix the login page", pane: pane, panes: ["a", "b"], tree: nil).spoken
            == "Fix the login page, shop, 2 panes, Claude needs you")
        #expect(FarTab(id: UUID(), session: session, name: "shop", pane: nil, panes: ["a"], tree: nil).spoken == "shop")
    }
}
