import IOSurface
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

    @Test func theNextTakesThePlaceOfWhatIsGone() {
        #expect([1, 4].nearest(to: 2, from: [1, 2, 3, 4]) == 4 && [1, 2].nearest(to: 4, from: [1, 2, 3, 4]) == 2)
        #expect([1, 4].nearest(to: 4, from: [1, 2, 3, 4]) == 4 && [1, 4].nearest(to: 7, from: [1, 2, 3, 4]) == nil && [].nearest(to: 1, from: [1]) == nil)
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

    /// One tab each would otherwise take a line each.
    @Test func smallSessionsShareALine() {
        #expect(TabOverviewLayout.lines([1, 1, 2, 1], [], columns: 4) == [[0, 1, 2], [3]])
        #expect(TabOverviewLayout.lines([1, 1, 1], [2], columns: 4) == [[0, 1], [2]])
        #expect(TabOverviewLayout.lines([6, 1, 0, 2], [2], columns: 3) == [[0], [1], [2, 3]])
        let l = TabOverviewLayout(sections: [1, 2], width: 1200, height: 600, aspect: 0.6)
        #expect(l.lines == [[0, 1]] && l.width(of: 2) == 2 * l.card.width + TabOverviewLayout.gap)
    }

    @Test func aWipedFrameIsBlank() throws {
        let surface = try #require(IOSurfaceCreate([
            kIOSurfaceWidth: 64, kIOSurfaceHeight: 32, kIOSurfaceBytesPerElement: 4,
            kIOSurfacePixelFormat: 0x42475241,
        ] as CFDictionary))
        #expect(TabOverviewModel.isBlank(surface))
        IOSurfaceLock(surface, [], nil)
        IOSurfaceGetBaseAddress(surface).storeBytes(of: 0xFF20_2020, as: UInt32.self)
        IOSurfaceUnlock(surface, [], nil)
        #expect(!TabOverviewModel.isBlank(surface))
    }
}
