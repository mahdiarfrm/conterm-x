import Foundation

extension String {
    /// Without what a terminal would do instead of showing it, and without the
    /// marks that have a line read in another order than it is written. For text
    /// that others wrote.
    public var withoutControls: String {
        func isBad(_ u: Unicode.Scalar) -> Bool {
            u.properties.generalCategory == .control && u != "\n" && u != "\t" || (0x202A...0x202E).contains(u.value) || (0x2066...0x2069).contains(u.value)
        }
        guard unicodeScalars.contains(where: isBad) else { return self }
        return String(String.UnicodeScalarView(unicodeScalars.filter { !isBad($0) }))
    }
}
