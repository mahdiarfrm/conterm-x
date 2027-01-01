import Foundation

/// What a terminal says of the mouse, `ESC [ < button ; column ; row M`, in what
/// came from it.
struct MouseReports {
    /// A button went down, or the wheel turned.
    private(set) var hasDeed = false
    /// Whether a button is down after them. Nil if none of them was about one.
    private(set) var isDown: Bool?
    /// What came besides them.
    private(set) var rest = Data()

    private enum Kind { case press, release, wheel, motion }

    init(in d: Data) {
        Self.go(through: d) { kind, _ in
            switch kind {
            case .press: (hasDeed, isDown) = (true, true)
            case .wheel: hasDeed = true
            case .release: isDown = false
            case .motion: break
            }
        } other: { rest += $0 }
    }

    /// Without what belongs to a button that is down since before: how it moved,
    /// and that it went up. `isOver` if it did. So it is when another goes down:
    /// then nobody told of the first.
    static func afterRelease(_ d: Data) -> (rest: Data, isOver: Bool) {
        var rest = Data(), isOver = false
        go(through: d) { kind, report in
            if isOver { return rest += report }
            switch kind {
            case .motion: break
            case .release: isOver = true
            case .press, .wheel: isOver = true; rest += report
            }
        } other: { rest += $0 }
        return (rest, isOver)
    }

    private static func go(through d: Data, report: (Kind, Data) -> Void, other: (Data) -> Void) {
        var at = d.startIndex
        while let r = d.range(of: Data("\u{1b}[<".utf8), in: at..<d.endIndex) {
            let fields = d[r.upperBound...].prefix(20).prefix { 0x30...0x39 ~= $0 || $0 == 0x3B }
            guard let last = d[fields.endIndex...].first, last == 0x4D || last == 0x6D,
                  let button = Int(String(decoding: fields.prefix { $0 != 0x3B }, as: UTF8.self)) else {
                other(d[at..<r.upperBound])
                at = r.upperBound
                continue
            }
            if at < r.lowerBound { other(d[at..<r.lowerBound]) }
            at = fields.endIndex + 1
            // 64 is for the wheel, 32 for motion, and a small `m` for a button that
            // went up.
            report(last == 0x6D ? .release : button & 64 != 0 ? .wheel : button & 32 != 0 ? .motion : .press, d[r.lowerBound..<at])
        }
        if at < d.endIndex { other(d[at...]) }
    }
}
