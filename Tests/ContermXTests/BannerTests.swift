import Foundation
import Testing
@testable import ContermX

@Suite("What a banner carries")
struct BannerTests {
    @Test(arguments: [("S", "ts://box"), ("S", nil), (nil, nil)] as [(String?, String?)])
    func thePlaceSurvivesTheBanner(session: String?, host: String?) {
        let place = PanePlace(pane: UUID(), session: session, host: host)
        #expect(PanePlace(userInfo: place.userInfo) == place)
    }

    @Test func aBannerOfAnOlderVersionNamesNoPlace() {
        #expect(PanePlace(userInfo: [:]) == nil)
        #expect(PanePlace(userInfo: ["pane": "not an ID"]) == nil)
    }
}
