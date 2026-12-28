import AppKit
import Testing
@testable import ContermX

struct AppIconTests {
    @Test func everyIconHasItsPicture() throws {
        let folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../Sources/ContermX/Resources")
        for icon in AppIcon.allCases where icon != .standard {
            let picture = try #require(NSImageRep(contentsOf: folder.appending(path: "icon-\(icon.rawValue).png")), "\(icon)")
            #expect(picture.pixelsWide == 512 && picture.pixelsHigh == 512 && picture.hasAlpha)
        }
    }
}
