import Foundation

/// What a terminal says of the mouse, `ESC [ < button ; column ; row M`, at the
/// start of what came from it.
struct MouseReports {
    /// A button went down, or the wheel turned.
    private(set) var hasDeed = false
    /// What comes after them.
    private(set) var rest: Data

    init(from d: Data) {
        let b = [UInt8](d)
        var at = 0
        while at + 3 < b.count, b[at] == 0x1B, b[at + 1] == 0x5B, b[at + 2] == 0x3C,
              let end = b[(at + 3)...].firstIndex(where: { !(0x30...0x39 ~= $0 || $0 == 0x3B) }), b[end] == 0x4D || b[end] == 0x6D {
            // 32 is for motion, and a small `m` for a button that went up.
            let button = Int(String(decoding: b[(at + 3)...].prefix { 0x30...0x39 ~= $0 }, as: UTF8.self)) ?? 32
            hasDeed = hasDeed || b[end] == 0x4D && button & 32 == 0
            at = end + 1
        }
        rest = Data(b[at...])
    }
}
