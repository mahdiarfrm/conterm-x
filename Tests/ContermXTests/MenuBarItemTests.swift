import AppKit
import Testing
@testable import ContermX

@MainActor struct MenuBarItemTests {
    @Test func theMarkIsATemplateThatFitsTheBar() throws {
        let mark = MenuBarItem.mark
        #expect(mark.isTemplate)
        #expect(mark.size.height <= 18)
        // Something is drawn, and none of it touches the edge.
        let side = 4, w = Int(mark.size.width) * side, h = Int(mark.size.height) * side
        let rep = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8,
                                                samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        mark.draw(in: NSRect(x: 0, y: 0, width: w, height: h))
        NSGraphicsContext.restoreGraphicsState()
        let alpha = { (x: Int, y: Int) in rep.colorAt(x: x, y: y)?.alphaComponent ?? 0 }
        #expect(alpha(w / 2, h / 2) > 0.9)
        #expect((0..<w).allSatisfy { alpha($0, 0) == 0 && alpha($0, h - 1) == 0 })
        #expect((0..<h).allSatisfy { alpha(0, $0) == 0 && alpha(w - 1, $0) == 0 })
    }

    @Test func itsMenuAlwaysHasAWayInAndOut() {
        let menu = NSMenu()
        MenuBarItem.shared.menuNeedsUpdate(menu)
        let titles = menu.items.map(\.title)
        #expect(titles.contains("New Window") && titles.contains("Settings…"))
        #expect(titles.last == "Quit Conterm X")
    }
}
