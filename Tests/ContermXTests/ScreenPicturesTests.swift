import CoreGraphics
import Foundation
import Testing
@testable import ContermX

@Suite("Pictures of screens")
struct ScreenPicturesTests {
    private func key(_ text: String, isList: Bool = false, scale: CGFloat = 1) -> ScreenPictures.Key {
        .init(pane: "P", text: text, cols: 80, isList: isList, width: 120, height: 60, inset: 4, top: 0, font: 10, family: nil, theme: nil, isDark: true, scale: scale)
    }

    /// The rows of the picture that have anything on them.
    private func inked(_ image: CGImage) -> [Int] {
        guard let data = image.dataProvider?.data as Data? else { return [] }
        return (0..<image.height).filter { y in data[(y * image.bytesPerRow)..<((y + 1) * image.bytesPerRow)].contains { $0 != 0 } }
    }

    @Test func itIsAsLargeAsThePixelsItCovers() throws {
        let image = try #require(ScreenPictures.render(key("hello", scale: 2)))
        #expect(image.width == 240 && image.height == 120)
        #expect(ScreenPictures.render(.init(pane: "P", text: "", cols: 80, isList: false, width: 0, height: 60, inset: 0, top: 0, font: 10, family: nil, theme: nil, isDark: true, scale: 1)) == nil)
    }

    /// Of a terminal the last lines count, of a list the first.
    @Test func aTerminalShowsItsLastLines() throws {
        let long = "first" + String(repeating: "\n", count: 30)
        #expect(try inked(#require(ScreenPictures.render(key(long)))).isEmpty)
        let list = try inked(#require(ScreenPictures.render(key(long, isList: true))))
        #expect(!list.isEmpty && list.allSatisfy { $0 < 20 })
    }

    @Test func aColourGoesOnInTheNextLine() throws {
        let image = try #require(ScreenPictures.render(key("\u{1b}[41m  \n  \u{1b}[0m")))
        #expect(inked(image).count > 16)
    }

    @MainActor @Test func itIsDrawnOnceAndStandsInAtOtherSizes() async throws {
        let pictures = ScreenPictures()
        let whole = ScreenPictures.Key(pane: "P", text: "a", cols: 80, isList: false, width: 100, height: 50, inset: 2, top: 0, font: nil, family: nil, theme: nil, isDark: true, scale: 1)
        let first = try #require(await pictures.draw(whole)), again = await pictures.draw(whole)
        #expect(first === again)
        let larger = ScreenPictures.Key(pane: "P", text: "b", cols: 80, isList: false, width: 300, height: 150, inset: 2, top: 0, font: nil, family: nil, theme: nil, isDark: true, scale: 1)
        #expect(pictures.picture(larger) == nil && pictures.standIn(larger) === first)
    }
}
