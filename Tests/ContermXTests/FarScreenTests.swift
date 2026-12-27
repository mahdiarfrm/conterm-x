import CxCore
import SwiftUI
import Testing
@testable import ContermX

@MainActor
@Suite struct FarScreenTests {
    private func runs(_ s: String) -> [(String, Color?, Color?)] {
        let a = ScreenText.styled(s, theme: nil)
        return a.runs.map { (String(a[$0.range].characters), $0.foregroundColor, $0.backgroundColor) }
    }

    @Test func coloursAndNothingElseOfASequence() {
        let r = runs("a\u{1b}[31mb\u{1b}[0m\u{1b}]8;;http://x\u{1b}\\c\u{1b}]8;;\u{7}\u{1b}[2Kd")
        #expect(r.map(\.0).joined() == "abcd")
        #expect(r.first { $0.0 == "b" }?.1 == ScreenText.color(1, nil))
    }

    @Test func everyWayToNameAColour() {
        for s in ["38;2;1;2;3", "38:2:1:2:3", "38:2::1:2:3"] { #expect(runs("\u{1b}[\(s)mx").first?.1 == ScreenText.rgb(1, 2, 3), "\(s)") }
        #expect(runs("\u{1b}[48;5;196mx").first?.2 == ScreenText.rgb(255, 0, 0))
        #expect(runs("\u{1b}[7;32mx").first?.2 == ScreenText.color(2, nil))
        #expect(ScreenText.color(300, nil) == nil && ScreenText.color(-1, nil) == nil)
        // Cut off in the middle.
        for s in ["\u{1b}", "\u{1b}[", "\u{1b}[38;2;1", "\u{1b}[38;5mx", "\u{1b}]8;;"] { _ = runs(s) }
    }

    @Test func panesLieAsInTheirTab() {
        func leaf(_ id: String) -> SessionStore.PaneTreeSnapshot { .leaf(cwd: nil, scrollback: nil, agentSession: nil, paneID: id) }
        let tree = SessionStore.PaneTreeSnapshot.split(axis: "horizontal", fraction: 0.25, first: leaf("a"),
                                                       second: .split(axis: "vertical", fraction: 0.5, first: leaf("b"), second: leaf("c")))
        let t = FarTab.tiles(tree, in: CGRect(x: 0, y: 0, width: 404, height: 204), gap: 4)
        #expect(t.map(\.0) == ["a", "b", "c"])
        #expect(t.map(\.1) == [CGRect(x: 0, y: 0, width: 100, height: 204), CGRect(x: 104, y: 0, width: 300, height: 100),
                               CGRect(x: 104, y: 104, width: 300, height: 100)])
    }

    @Test func onlyAShellNobodyUsedIsUnused() throws {
        func pane(_ more: String) throws -> Cx.PaneInfo {
            try JSONDecoder().decode(Cx.PaneInfo.self, from: Data(#"{"id":"a","pid":1,"size":{"cols":80,"rows":24,"xpix":0,"ypix":0},"attached":false,"created":0\#(more)}"#.utf8))
        }
        // Dates are counted from 2001 here, `changed` from 1970.
        let start = Date(timeIntervalSinceReferenceDate: 0).timeIntervalSince1970
        let fresh = #","running":false,"changed":\#(start + 1)"#
        #expect(DetachedSessions.isUnused(try pane(fresh)))
        for used in ["", #","running":false"#, #","running":true,"changed":\#(start + 1)"#, #","running":false,"changed":\#(start + 60)"#,
                     fresh + #","command":"ls""#, fresh + #","exitCode":0"#, fresh + #","label":"x""#] {
            #expect(!DetachedSessions.isUnused(try pane(used)), "\(used)")
        }
    }

    @available(macOS 14.4, *)
    @Test func machinesInAMenuHaveTheirIcons() {
        let menu = NSHostingMenu(rootView: MachineChoices(here: nil, known: [nil, "box"], others: ["third"]) { _ in }.labelStyle(.titleOnly))
        menu.update()
        let rows = menu.items.filter { !$0.isSectionHeader && !$0.isSeparatorItem }
        #expect(rows.map(\.title) == ["This Mac", "box", "third"])
        #expect(rows.allSatisfy { $0.image != nil })
        #expect(rows.map(\.state) == [.on, .off, .off])
    }

    @Test func aCommandIsNamedWithoutWhatItWasGiven() {
        #expect(Running.name(of: "KEY=secret /usr/bin/npm run dev") == "npm")
        for hidden in [#"KEY="my secret" ./deploy"#, "KEY='a b' ./deploy", #"KEY=a\ b ./deploy"#, "KEY=$(pass show x) ./deploy", " ./deploy"] {
            #expect(Running.name(of: hidden) == nil, "\(hidden)")
        }
    }

    @Test func aScreenTooLargeToDrawIsLeftOut() {
        #expect(Elsewhere.end(String(repeating: "\u{1b}[31mx", count: 200_000)).isEmpty)
        #expect(Elsewhere.end("a\nb\n\n") == "a\nb")
    }

    @Test func aTransferEndsItsProgram() throws {
        for early in [true, false] {
            let p = Process(), t = Transfer()
            p.executableURL = URL(fileURLWithPath: "/bin/sleep")
            p.arguments = ["30"]
            if early { t.cancel() }
            try p.run()
            t.began(p)
            if !early { t.cancel() }
            p.waitUntilExit()
            #expect(t.isCancelled && p.terminationReason == .uncaughtSignal)
        }
    }
}
