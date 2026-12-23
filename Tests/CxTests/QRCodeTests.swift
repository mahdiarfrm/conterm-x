@testable import CxCore
import Foundation
import Testing
#if canImport(CoreImage)
import CoreImage
#endif

struct QRCodeTests {
    @Test func links() {
        let l = MachineLink(name: "Küche & Co", host: "studio.t.ts.net", port: 4279)
        #expect(MachineLink(l.text) == l)
        #expect(MachineLink("CONTERM-X://machine?host=box&port=1") == MachineLink(name: "box", host: "box", port: 1))
        for bad in ["", "https://machine?host=a&port=1", "conterm-x://other?host=a&port=1", "conterm-x://machine?port=1", "conterm-x://machine?host=a",
                    "conterm-x://machine?host=a&port=0", "conterm-x://machine?host=a&port=70000", "conterm-x://machine?host=me@box&port=1",
                    "conterm-x://machine?host=a%20b&port=1", "conterm-x://machine?host=a/b&port=1"] {
            #expect(MachineLink(bad) == nil, "\(bad)")
        }
        #expect(MachineLink("conterm-x://machine?host=a&port=1&name=x%0Ay")?.name == "xy")
    }
    @Test func sessionLinks() {
        let s = UUID().uuidString, p = UUID().uuidString
        for host in ["studio", "ts://studio.t.ts.net", "me@Studio", "studio.local"] {
            let l = SessionLink(machine: host, session: s, pane: p)
            #expect(SessionLink(l.text) == l)
            #expect(l.isOn("ts://studio") && l.isOn("me@studio.lan") && !l.isOn("studio2"))
            #expect(!l.text.contains("me@"))
        }
        #expect(SessionLink(machine: "me@10.0.0.7", session: s).isOn("10.0.0.7"))
        #expect(!SessionLink(machine: "10.0.0.7", session: s).isOn("10.0.0.8"))
        #expect(SessionLink("conterm-x://session/\(s.lowercased())?on=a") == SessionLink(machine: "a", session: s))
        for bad in ["", "conterm-x://session/\(s)", "conterm-x://session/x?on=a", "conterm-x://session/\(s)/x?on=a", "https://session/\(s)?on=a",
                    "conterm-x://machine/\(s)?on=a", "conterm-x://session/\(s)?on=a&pane=ls", "conterm-x://session/\(s)?on=a%0Ab", "conterm-x://session/\(s)?on=-oProxy/x"] {
            #expect(SessionLink(bad) == nil, "\(bad)")
        }
    }
    @Test func tooLong() {
        #expect(QRCode(String(repeating: "a", count: 213)) != nil)
        #expect(QRCode(String(repeating: "a", count: 214)) == nil)
    }

    #if canImport(CoreImage)
    /// Every version, read back by a reader that isn't ours.
    @Test(arguments: [1, 14, 15, 26, 27, 42, 62, 84, 106, 122, 152, 180, 181, 213]) func isRead(_ length: Int) throws {
        let text = String((0..<length).map { Character(UnicodeScalar(UInt8(33 + $0 * 7 % 90))) })
        let q = try #require(QRCode(text))
        let step = 8, side = (q.size + 8) * step
        var px = [UInt8](repeating: 255, count: side * side)
        for y in 0..<side { for x in 0..<side where q[x / step - 4, y / step - 4] { px[y * side + x] = 0 } }
        let image = CIImage(bitmapData: Data(px), bytesPerRow: side, size: .init(width: side, height: side), format: .L8, colorSpace: nil)
        let reader = try #require(CIDetector(ofType: CIDetectorTypeQRCode, context: nil, options: [CIDetectorAccuracy: CIDetectorAccuracyHigh]))
        #expect(reader.features(in: image).compactMap { ($0 as? CIQRCodeFeature)?.messageString } == [text], "version \((q.size - 17) / 4)")
    }
    #endif
}
