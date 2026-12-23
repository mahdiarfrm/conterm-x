import CxCore
import Testing

@Suite struct KeyTests {
    private func k(_ s: String) -> KeyChord { try! KeyChord(parsing: s) }

    @Test func readsKeys() throws {
        #expect(k("cmd+shift+y") == KeyChord([.cmd, .shift], "y"))
        #expect(k("Alt + Return") == KeyChord(.opt, "enter"))
        #expect(k("ctrl+plus") == KeyChord(.ctrl, "+") && k("ctrl+plus").description == "ctrl+plus")
        #expect(k("shift+cmd+up").symbols == "⇧⌘↑")
        #expect(try KeyChord.sequence("ctrl+a > n") == [k("ctrl+a"), k("n")])
        for bad in ["", "cmd+", "hyper+x", "cmd+nope", "cmd++"] { #expect(throws: KeyChord.Problem.self) { try KeyChord(parsing: bad) } }
        for bad in ["ctrl+a >", "> n", "ctrl+a > > n"] { #expect(throws: KeyChord.Problem.self) { try KeyChord.sequence(bad) } }
    }

    @Test func typingIsNeverTaken() {
        var m = KeyMachine()
        for s in ["y", "shift+y", "opt+y", "enter", "esc", "space", "shift+tab", "up"] {
            #expect(throws: KeyChord.Problem.self) { try m.bind([k(s)], to: "x") }
            #expect(m.press([k(s)], at: 0) == .pass)
        }
        for s in ["ctrl+y", "cmd+y", "f5", "opt+left"] { #expect(throws: Never.self) { try m.bind([k(s)], to: "x") } }
    }

    @Test func aSequenceWaitsAndGivesUp() throws {
        var m = KeyMachine()
        try m.bind(KeyChord.sequence("ctrl+a > n"), to: "new")
        try m.bind(KeyChord.sequence("ctrl+a > g > s"), to: "deep")
        #expect(m.press([k("n")], at: 0) == .pass)
        #expect(m.press([k("ctrl+a")], at: 0) == .swallow && m.isWaiting(at: 1) && !m.isWaiting(at: 2))
        #expect(m.press([k("n")], at: 1) == .run("new"))
        #expect(m.press([k("n")], at: 1) == .pass)
        // Too late: the key is typing again.
        _ = m.press([k("ctrl+a")], at: 10)
        #expect(m.press([k("n")], at: 10 + KeyMachine.patience) == .pass)
        // Each key gives the next as long again.
        _ = m.press([k("ctrl+a")], at: 20)
        #expect(m.press([k("g")], at: 21) == .swallow)
        #expect(m.press([k("s")], at: 22) == .run("deep"))
        // One that fits nothing ends it; so does esc; ⌘Q still quits.
        for (key, out) in [("x", KeyMachine.Outcome.swallow), ("esc", .swallow), ("cmd+q", .pass), ("ctrl+a", .pass)] {
            _ = m.press([k("ctrl+a")], at: 30)
            #expect(m.press([k(key)], at: 30) == out)
            #expect(m.press([k("n")], at: 30) == .pass)
        }
    }

    @Test func aModeKeepsItsKeys() throws {
        var m = KeyMachine()
        try m.bind([k("h")], to: "wider", in: "resize")
        try m.bind([k("cmd+r")], to: CxActions.entering("resize"))
        try m.bind([k("cmd+y")], to: "other")
        #expect(m.press([k("h")], at: 0) == .pass)
        #expect(m.press([k("cmd+r")], at: 0) == .entered("resize") && m.mode == "resize")
        #expect(m.press([k("h")], at: 9) == .run("wider") && m.press([k("h")], at: 99) == .run("wider"))
        #expect(m.press([k("z")], at: 99) == .swallow)
        #expect(m.press([k("cmd+q")], at: 99) == .pass && m.press([k("cmd+y")], at: 99) == .run("other"))
        #expect(m.press([k("esc")], at: 99) == .left && m.press([k("h")], at: 99) == .pass)
        #expect(throws: KeyChord.Problem.self) { try m.bind([k("esc")], to: "x", in: "resize") }
    }

    @Test func aKeyIsReadInMoreThanOneWay() throws {
        var m = KeyMachine()
        try m.bind([k("cmd+?")], to: "help")
        #expect(m.press([k("cmd+shift+/"), k("cmd+?")], at: 0) == .run("help"))
    }

    @Test func clashesAreProblems() throws {
        var c = CxConfig()
        c.actions = [.init(name: "A", icon: nil, detail: nil, hidden: nil)]
        c.keys = [.init(keys: "ctrl+a > n", action: "A", mode: nil, line: 1), .init(keys: "ctrl+a", action: "A", mode: nil, line: 2),
                  .init(keys: "cmd+y", action: "B", mode: nil, line: 3), .init(keys: "cmd+t", action: "new-tab", mode: nil, line: 4),
                  .init(keys: "y", action: "A", mode: nil, line: 5)]
        _ = c.machine()
        #expect(c.problems.map(\.line) == [2, 3, 5])
    }
}
