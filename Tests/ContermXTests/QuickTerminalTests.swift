import AppKit
import Carbon.HIToolbox
import Testing
@testable import ContermX

@Suite struct QuickTerminalTests {
    @Test func aCopyUnderTestLeavesTheKeyAlone() {
        #expect(QuickTerminal.mayRegister(env: [:], isolated: false))
        #expect(!QuickTerminal.mayRegister(env: [:], isolated: true))
        #expect(!QuickTerminal.mayRegister(env: ["CONTERM_BACKGROUND": "1"], isolated: false))
        #expect(QuickTerminal.mayRegister(env: ["CONTERM_BACKGROUND": "1", "CONTERM_QUICK_TERMINAL": "1"], isolated: true))
    }

    @Test func keysAreKeptAndNamed() throws {
        let key = HotKey.controlGrave
        #expect(HotKey(stored: key.stored) == key)
        #expect(key.label.hasPrefix("⌃") && key.label.count == 2)
        #expect(HotKey(stored: "") == nil && HotKey(stored: "50") == nil && HotKey(stored: "900:1") == nil)
        let space = try #require(HotKey(code: 49, flags: [.option, .command, .shift]))
        #expect(space.label == "⌥⇧⌘Space")
    }

    @Test func aKeyNeedsAModifierUnlessItIsAFunctionKey() {
        #expect(HotKey(code: 0, flags: []) == nil)
        #expect(HotKey(code: 0, flags: .shift) == nil)
        #expect(HotKey(code: 0, flags: .control) != nil)
        #expect(HotKey(code: 122, flags: [])?.label == "F1")
    }

    /// A real registration, of a key nobody presses: ⌃⌥⇧⌘F20.
    @MainActor @Test func aRegisteredKeyIsHeardAndIsNotGivenTwice() throws {
        let key = try #require(HotKey(code: UInt16(kVK_F20), flags: [.command, .control, .option, .shift]))
        var pressed = 0
        var first = HotKeyRegistration(key) { pressed += 1 }
        try #require(first != nil)
        #expect(HotKeyRegistration(key) {} == nil)
        var event: EventRef?
        CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, EventAttributes(kEventAttributeNone), &event)
        SendEventToEventTarget(event, GetEventDispatcherTarget())
        #expect(pressed == 1)
        first = nil
        #expect(HotKeyRegistration(key) {} != nil)
    }

    @Test func thePanelHangsFromTheTopOfItsScreen() {
        for screen in [CGRect(x: 0, y: 0, width: 1440, height: 875), CGRect(x: -900, y: 300, width: 900, height: 1500),
                       CGRect(x: 1440, y: -200, width: 3840, height: 2100)] {
            let f = QuickTerminal.frame(in: screen)
            #expect(f.maxY == screen.maxY)
            #expect(abs(f.midX - screen.midX) <= 1)
            let glass = f.insetBy(dx: QuickTerminal.margin, dy: 0)
            #expect(glass.minX >= screen.minX && glass.maxX <= screen.maxX && glass.width <= 1280)
        }
    }

    @Test func shortcutsOfTheWindowBehindStayThere() {
        #expect(QuickPanel.answer("w", shift: false) == .hide)
        for key in ["t", "d", "k", "f"] { #expect(QuickPanel.answer(key, shift: false) == .drop) }
        for key in ["c", "v", "a", "q", "=", ","] { #expect(QuickPanel.answer(key, shift: false) == .pass) }
    }
}
