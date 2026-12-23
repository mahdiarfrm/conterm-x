import QuartzCore
import Testing
@testable import ContermX

@MainActor struct PaneMotionTests {
    @Test(arguments: [CGPoint.zero, CGPoint(x: 0.5, y: 0.5)])
    func scalesAboutTheMiddle(anchor: CGPoint) {
        let size = CGSize(width: 200, height: 100)
        let m = CATransform3DGetAffineTransform(PaneMotion.start(size: size, anchor: anchor, scale: 0.9, shift: .zero))
        // The middle, measured from the anchor, stays where it was.
        let middle = CGPoint(x: (0.5 - anchor.x) * size.width, y: (0.5 - anchor.y) * size.height)
        let moved = middle.applying(m)
        #expect(abs(moved.x - middle.x) < 0.001 && abs(moved.y - middle.y) < 0.001)
    }

    @Test func aClipSaysHowMuch() {
        #expect(Pane.Clip(pasted: false, text: "ls\n").label == "Copied")
        #expect(Pane.Clip(pasted: true, text: "a\nb\nc").label == "Pasted 3 lines")
    }
}
