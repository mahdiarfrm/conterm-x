import Testing
@testable import ContermX

struct DotFigureTests {
    @Test(arguments: DotFigure.allCases) func loopsInsideItsFrame(_ figure: DotFigure) {
        for i in 0..<200 {
            let spots = figure.spots(at: Double(i) / 200)
            #expect(!spots.isEmpty && spots.allSatisfy {
                abs($0.x) <= 1.001 && abs($0.y) <= 1.001 && (0...1.001).contains($0.light) && (0...0.3).contains($0.size)
            }, "\(figure) at \(i)")
        }
        // The last frame leads into the first: each spot has one near it.
        let first = figure.spots(at: 0), last = figure.spots(at: 0.9999)
        for spot in last where spot.light > 0.3 {
            #expect(first.contains { abs($0.x - spot.x) < 0.03 && abs($0.y - spot.y) < 0.03 }, "\(figure)")
        }
    }
}
