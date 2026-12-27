import Foundation

/// What the next command of a shell prints, for `cx run`. By the marks a shell
/// puts around it.
final class Capture {
    private(set) var isOn = false
    /// Of the last one, as text.
    private(set) var output: String?
    private var soFar: Data?
    private var startsHere = false
    /// Past this only the end is kept, which is where results are.
    private static let limit = 4 << 20

    func next() { isOn = true; output = nil }

    func began() {
        guard isOn else { return }
        soFar = Data()
        startsHere = true
    }
    func ended(_ render: (Data) -> String) {
        guard let all = soFar else { return }
        output = render(all)
        soFar = nil
        isOn = false
    }

    /// Hands output to `write` in pieces that each start at a mark, so that
    /// `began` and `ended`, called from within it, say where in the output that
    /// was.
    func pass(_ raw: UnsafeRawBufferPointer, to write: (UnsafeRawBufferPointer) -> Void) {
        guard isOn else { return write(raw) }
        var starts = [0]
        let mark = Array("\u{1b}]133;".utf8)
        var i = 1
        while i + mark.count <= raw.count {
            if raw[i] == 0x1B, (1..<mark.count).allSatisfy({ raw[i + $0] == mark[$0] }) { starts.append(i) }
            i += 1
        }
        for (k, s) in starts.enumerated() {
            let piece = UnsafeRawBufferPointer(rebasing: raw[s..<(k + 1 < starts.count ? starts[k + 1] : raw.count)])
            startsHere = false
            write(piece)
            guard soFar != nil else { continue }
            var d = Data(piece)
            if startsHere {
                // Everything up to the end of the mark is not output.
                if let bel = d.firstIndex(of: 0x07) { d = Data(d[(bel + 1)...]) }
                else if let st = d.range(of: Data([0x1B, 0x5C])) { d = Data(d[st.upperBound...]) }
            }
            soFar!.append(d)
            if soFar!.count > Self.limit { soFar = Data(soFar!.suffix(Self.limit / 2)) }
        }
    }
}
