import Foundation
import Testing
@testable import ContermX

@MainActor
@Suite struct TabWidthsTests {
    private func fit(_ ideal: [CGFloat], _ room: CGFloat, _ style: TabWidths.Style) -> [CGFloat] {
        TabWidths.fit(ideal: ideal, room: room, gap: 8, style: style)
    }
    private func total(_ w: [CGFloat]) -> CGFloat { w.reduce(0, +) + 8 * CGFloat(max(0, w.count - 1)) }

    @Test func equalTabsShareTheRowUpToALimit() {
        #expect(fit([90, 200], 2000, .equal) == [TabWidths.most, TabWidths.most])
        let w = fit([90, 200, 300], 400, .equal)
        #expect(Set(w).count == 1 && total(w) <= 400)
    }

    @Test func titledTabsOnlyCutTheLongest() {
        #expect(fit([90, 120], 600, .titles) == [90, 120])
        let w = fit([90, 200, 220], 400, .titles)
        #expect(w[0] == 90 && w[1] == w[2] && total(w) <= 400)
    }

    @Test func neverBelowAMarkAndANumber() {
        for style in [TabWidths.Style.equal, .titles, .numbers] {
            #expect(fit(Array(repeating: 150, count: 40), 600, style).allSatisfy { $0 == TabWidths.least })
        }
        #expect(fit([], 600, .equal).isEmpty)
    }

    @Test(arguments: [(0, 2, [1, 2, 0]), (2, 0, [2, 0, 1]), (1, 1, [0, 1, 2])])
    func movingATabTakesTheTargetsPlace(from: Int, to: Int, order: [Int]) {
        let state = AppState(prefs: Preferences(), ghostty: nil, showLaunchOverlay: false)
        while state.tabs.count < 3 { state.addTab() }
        let ids = state.tabs.map(\.id)
        state.moveTab(ids[from], to: ids[to])
        #expect(state.tabs.map(\.id) == order.map { ids[$0] })
    }
}
