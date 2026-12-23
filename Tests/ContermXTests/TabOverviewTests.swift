import Foundation
import Testing
@testable import ContermX

@MainActor struct TabOverviewTests {
    @Test func arrowsWalkTheCards() {
        let id = (0..<5).map { _ in UUID() }
        let rows = [[id[0], id[1], id[2]], [id[3], id[4]]]
        let next = { (i: Int, w: TabOverviewModel.Move) in TabOverviewModel.next(from: id[i], w, in: rows) }
        #expect(next(2, .right) == id[3])
        #expect(next(3, .left) == id[2])
        #expect(next(2, .down) == id[4])
        #expect(next(4, .up) == id[1])
        #expect(next(0, .left) == nil && next(0, .up) == nil && next(4, .right) == nil && next(4, .down) == nil)
    }

    @Test func cardsFitTheWindow() {
        for sections in [[1], [2], [5], [3, 4], [12, 7, 9]] {
            for width in [CGFloat(480), 1056, 2200] {
                let l = TabOverviewLayout(sections: sections, width: width, height: 600, aspect: 0.6)
                let row = CGFloat(l.columns) * l.card.width + CGFloat(l.columns - 1) * TabOverviewLayout.gap
                #expect(row <= width - 2 * TabOverviewLayout.margin + 0.5)
                #expect(l.rows(Array(0..<sections[0])).flatMap { $0 } == Array(0..<sections[0]))
            }
        }
    }
}
