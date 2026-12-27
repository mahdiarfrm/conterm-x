import CxCore
import Foundation
import Testing
@testable import ContermX

/// A branch of an earlier moment is laid out by the server, from a history that
/// leaves out what belongs to a window. A window must be able to read it.
struct ServerLayoutTests {
    @Test func aWindowReadsALayoutWithoutItsPlace() throws {
        let kept = #"{"selectedIndex":0,"tabs":[{"title":"shop","customTitle":false,"indexLabel":"Terminal 1","tree":{"kind":"leaf","paneID":"a"}}]}"#
        #expect(throws: DecodingError.self) { try JSONDecoder().decode(SessionStore.Window.self, from: Data(kept.utf8)) }
        let data = try #require(Arrangement(Data(kept.utf8))?.data)
        #expect(try JSONDecoder().decode(SessionStore.Window.self, from: data).tabs.map(\.title) == ["shop"])
    }
}
