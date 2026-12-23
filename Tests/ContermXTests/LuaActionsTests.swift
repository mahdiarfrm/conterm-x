import AppKit
import CxCore
import Testing
@testable import ContermX

@MainActor @Suite struct LuaActionsTests {
    @Test func everyBuiltinHasAnAnswer() {
        #expect(Set(AppDelegate.actionSelectors.keys) == CxActions.builtin)
        for s in AppDelegate.actionSelectors.values { #expect(AppDelegate.instancesRespond(to: s)) }
    }

    private func press(_ code: UInt16, _ flags: NSEvent.ModifierFlags, _ c: String = "y", at t: TimeInterval = 1) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: t, windowNumber: 0,
                         context: nil, characters: c, charactersIgnoringModifiers: c, isARepeat: false, keyCode: code)!
    }

    @Test func readsPresses() {
        #expect(LuaActions.chords(press(126, [.command, .shift])) == [KeyChord([.cmd, .shift], "up")])
        #expect(LuaActions.chords(press(96, [])) == [KeyChord([], "f5")])
    }

    @Test func typingInTheAppIsLeftAlone() {
        let lua = LuaActions()
        var ran: [String] = []
        lua.perform = { ran.append($0) }
        var c = CxConfig()
        c.keys = [.init(keys: "f5", action: "new-tab"), .init(keys: "f6 > f7", action: "split-right")]
        lua.take(c)
        #expect(!lua.press(press(96, []), typing: true) && ran.isEmpty)
        #expect(lua.press(press(96, []), typing: false) && ran == ["new-tab"])
        #expect(lua.press(press(97, []), typing: false) && lua.press(press(98, []), typing: true) && ran.last == "split-right")
        #expect(!lua.press(press(98, []), typing: false))
    }

    @Test func errorsAreShort() {
        let e = Data("loading\ncx: /Users/x/.config/conterm-x/init.lua:3: cx.read: no such pane: a/b\n".utf8)
        #expect(LuaActions.lastLine(e) == "init.lua:3: cx.read: no such pane: a/b")
    }
}
