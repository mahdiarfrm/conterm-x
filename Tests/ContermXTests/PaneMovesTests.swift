import Foundation
import Testing
@testable import ContermX

@MainActor @Suite struct PaneMovesTests {
    @Test func theFolderKnowsWhichWayItWent() {
        let pane = Pane()
        pane.cwd = "/a/b"
        pane.cwd = "/a/b/c"
        #expect(!pane.wentUp)
        pane.cwd = "/a"
        #expect(pane.wentUp)
        pane.cwd = "/a"
        #expect(pane.wentUp)
    }

    @Test func aboutOpensOverTheMiddleAndOnTheScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1000, height: 800), size = CGSize(width: 500, height: 400)
        #expect(AboutPanel.origin(of: size, over: CGRect(x: 200, y: 100, width: 600, height: 600), in: screen) == CGPoint(x: 250, y: 200))
        #expect(AboutPanel.origin(of: size, over: CGRect(x: 800, y: 700, width: 400, height: 300), in: screen) == CGPoint(x: 500, y: 400))
        #expect(AboutPanel.origin(of: size, over: CGRect(x: -300, y: -300, width: 400, height: 300), in: screen) == .zero)
    }
}
