import Testing
@testable import ContermX

struct DotSphereTests {
    private func places(_ t: Double) -> Set<[Int]> {
        Set(DotCube.dots(at: t).map { [Int(($0.x * 50).rounded()), Int(($0.y * 50).rounded())] })
    }

    @Test func theLoopEndsWhereItBegan() {
        let first = DotCube.dots(at: 0), last = DotCube.dots(at: DotCube.period - 0.0001)
        #expect(first.count == 26)
        // The turns shuffle the pieces, so the same places, by other dots.
        for dot in last {
            #expect(first.contains { abs($0.x - dot.x) < 0.02 && abs($0.y - dot.y) < 0.02 })
        }
    }

    @Test func itFallsIntoALine() {
        // The start of the hold, before the ripple.
        let hold = DotCube.period - 0.6 - 0.9 + 0.001
        #expect(places(hold).count == DotCube.line)
        #expect(DotCube.dots(at: hold).allSatisfy { abs($0.y) < 0.01 })
    }

    @Test func itStaysInsideItsFrame() {
        for i in 0..<120 {
            let dots = DotCube.dots(at: Double(i) / 120 * DotCube.period)
            #expect(dots.allSatisfy { abs($0.x) <= 1.001 && abs($0.y) <= 1.001 && (-0.001...1.001).contains($0.near) })
        }
    }
}
