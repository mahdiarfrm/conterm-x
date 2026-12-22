import CxCore
import Foundation
import Testing

@Suite struct ProtocolTests {
    @Test func framesSurviveAnySplit() throws {
        let stream = Cx.frame(.output, Data("héllo".utf8)) + Cx.frame(.input, Data()) + Cx.frame(.exit, Data([1, 0, 0, 0]))
        for step in 1...stream.count {
            var p = Cx.Parser()
            var got: [(Cx.Kind, Data)] = []
            var i = 0
            while i < stream.count {
                p.push(stream[i..<min(i + step, stream.count)])
                while let f = try p.next() { got.append(f) }
                i += step
            }
            #expect(got.map(\.0) == [.output, .input, .exit])
            #expect(got.first?.1 == Data("héllo".utf8))
        }
    }

    @Test func garbageIsRejected() {
        var p = Cx.Parser()
        p.push(Data("GET / HTTP/1.1".utf8))
        #expect(throws: Cx.Parser.Malformed.self) { try p.next() }
    }

    @Test func sizeRoundTripsAndNeverReachesZero() {
        let s = Cx.Size(cols: 300, rows: 90, xpix: 2400, ypix: 1800)
        #expect(Cx.Size(data: s.data) == s)
        #expect(Cx.Size(cols: 0, rows: 0) == Cx.Size(cols: 1, rows: 1))
    }
}
