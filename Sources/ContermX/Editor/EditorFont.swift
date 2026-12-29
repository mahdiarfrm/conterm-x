import AppKit
import CoreText

/// The font of the terminals, measured the way the terminal engine does it, so
/// that an editor beside a shell has the same letters in the same cells.
///
/// Everything here is in pixels of the screen it is for.
@MainActor
final class EditorFont {
    struct Traits: OptionSet, Hashable {
        let rawValue: Int
        static let bold = Traits(rawValue: 1), italic = Traits(rawValue: 2)
    }
    /// What the font is made from. Another one means another font.
    struct Choice: Equatable {
        var family: String?
        var size: Double
        var scale: CGFloat
        /// `adjust-cell-width` and `adjust-cell-height`, as the config has them.
        var wider: String?
        var higher: String?
        /// `font-feature`, such as `-calt`.
        var features: [String] = []
    }

    let choice: Choice
    /// Whole pixels, or cells would not meet.
    let cell: (width: Int, height: Int)
    /// From the top of a cell.
    let baseline: Int
    let line: (underline: Int, strike: Int, thickness: Int)
    private let faceHeight: CGFloat, capHeight: CGFloat
    private var faces: [Traits: CTFont] = [:]
    private let symbols: CTFont?

    init(_ c: Choice) {
        choice = c
        let px = c.size * c.scale
        let own = c.family.flatMap { Self.face($0, px) }
        var faces: [Traits: CTFont] = [:]
        for t in [Traits(), .bold, .italic, [.bold, .italic]] {
            faces[t] = Self.with(c.features, own.map { Self.styled($0, t) } ?? Self.standard(t, px))
        }
        self.faces = faces
        symbols = Self.descriptor("symbols-nerd-font").map { CTFontCreateWithFontDescriptor($0, px, nil) }
        let face = faces[[]]!, m = Self.measures(face)
        faceHeight = m.ascent - m.descent + m.gap
        capHeight = CTFontGetCapHeight(face)

        var glyphs = [CGGlyph](repeating: 0, count: 95), letters = (32..<127).map { UniChar($0) }
        CTFontGetGlyphsForCharacters(face, &letters, &glyphs, 95)
        let widest = glyphs.map { g in var g = g; return CTFontGetAdvancesForGlyphs(face, .horizontal, &g, nil, 1) }.max() ?? px * 0.6
        let width = max(1, widest.rounded()), height = max(1, faceHeight.rounded())
        // The face sits in the middle of the cell, however the height was
        // rounded.
        var fromBottom = (m.gap / 2 - m.descent - (height - faceHeight) / 2).rounded()
        let w = max(1, Self.adjust(width, c.wider)), h = max(1, Self.adjust(height, c.higher))
        fromBottom += ((h - height) / 2).rounded(.down)
        cell = (Int(w), Int(h))
        baseline = Int(h - fromBottom)
        let thickness = max(1, CTFontGetUnderlineThickness(face).rounded(.up))
        line = (min(Int(h - thickness), Int((h - fromBottom - CTFontGetUnderlinePosition(face) - thickness / 2).rounded())),
                Int((h - fromBottom - CTFontGetXHeight(face) / 2).rounded()), Int(thickness))
    }

    /// The size of a cell in points.
    var cellSize: CGSize { .init(width: CGFloat(cell.width) / choice.scale, height: CGFloat(cell.height) / choice.scale) }
    /// For text that the system lays out, in points.
    func text(_ t: Traits = []) -> NSFont { CTFontCreateCopyWithAttributes(faces[t] ?? faces[[]]!, choice.size, nil, nil) as NSFont }
    var plain: CTFont { text() as CTFont }

    // MARK: Faces

    /// The one the terminal engine brings along. Its weight is on an axis.
    private static func standard(_ t: Traits, _ px: CGFloat) -> CTFont {
        guard let d = descriptor(t.contains(.italic) ? "jetbrains-mono-italic" : "jetbrains-mono") else {
            return styled(CTFontCreateWithName("Menlo" as CFString, px, nil), t)
        }
        let weight = 0x77676874   // wght
        return CTFontCreateWithFontDescriptor(CTFontDescriptorCreateCopyWithVariation(d, weight as CFNumber, t.contains(.bold) ? 700 : 400), px, nil)
    }
    /// The icons of Nerd Fonts, for what a font lacks.
    static var symbols: CTFontDescriptor? { descriptor("symbols-nerd-font") }
    private static var descriptors: [String: CTFontDescriptor] = [:]
    /// Used without making it a font of the system, or of the app's own menus.
    private static func descriptor(_ name: String) -> CTFontDescriptor? {
        if let d = descriptors[name] { return d }
        guard let url = Bundle.main.url(forResource: name, withExtension: "ttf") ?? Bundle.module.url(forResource: name, withExtension: "ttf"),
              let d = (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor])?.first else { return nil }
        descriptors[name] = d
        return d
    }
    private static func face(_ family: String, _ px: CGFloat) -> CTFont? {
        let d = CTFontDescriptorCreateWithAttributes([kCTFontFamilyNameAttribute: family] as CFDictionary)
        // Or another font would come in its place.
        guard let found = CTFontDescriptorCreateMatchingFontDescriptor(d, NSSet(object: kCTFontFamilyNameAttribute)) else { return nil }
        return CTFontCreateWithFontDescriptor(found, px, nil)
    }
    private static func styled(_ f: CTFont, _ t: Traits) -> CTFont {
        var want: CTFontSymbolicTraits = []
        if t.contains(.bold) { want.insert(.traitBold) }
        if t.contains(.italic) { want.insert(.traitItalic) }
        if want.isEmpty { return f }
        if let g = CTFontCreateCopyWithSymbolicTraits(f, 0, nil, want, [.traitBold, .traitItalic]) { return g }
        guard t.contains(.italic) else { return f }
        // It has no such style, so it is slanted.
        var slant = CGAffineTransform(a: 1, b: 0, c: 0.2, d: 1, tx: 0, ty: 0)
        return CTFontCreateCopyWithAttributes(f, 0, &slant, nil)
    }
    private static func with(_ features: [String], _ f: CTFont) -> CTFont {
        let all: [[CFString: Any]] = features.flatMap { $0.split(separator: ",") }.compactMap { one in
            var s = one.trimmingCharacters(in: CharacterSet(charactersIn: " \"'"))
            var value = 1
            if s.hasPrefix("-") { value = 0; s.removeFirst() } else if s.hasPrefix("+") { s.removeFirst() }
            if let eq = s.firstIndex(of: "=") { value = Int(s[s.index(after: eq)...]) ?? 1; s = String(s[..<eq]) }
            return s.utf8.count == 4 ? [kCTFontOpenTypeFeatureTag: s, kCTFontOpenTypeFeatureValue: value] : nil
        }
        guard !all.isEmpty else { return f }
        return CTFontCreateCopyWithAttributes(f, 0, nil, CTFontDescriptorCreateWithAttributes([kCTFontFeatureSettingsAttribute: all] as CFDictionary))
    }

    /// From the tables of the font itself: what CoreText says is rounded for
    /// some. In the order of preference that the terminal engine has.
    private static func measures(_ f: CTFont) -> (ascent: CGFloat, descent: CGFloat, gap: CGFloat) {
        let unit = CTFontGetSize(f) / CGFloat(CTFontGetUnitsPerEm(f))
        func table(_ tag: String, _ at: [Int]) -> [CGFloat]? {
            let code = tag.utf8.reduce(CTFontTableTag(0)) { $0 << 8 | CTFontTableTag($1) }
            guard let d = CTFontCopyTable(f, code, []) as Data?, let last = at.max(), d.count >= last + 2 else { return nil }
            return at.map { CGFloat(Int16(bitPattern: UInt16(d[$0]) << 8 | UInt16(d[$0 + 1]))) * unit }
        }
        let typo = table("OS/2", [68, 70, 72])
        if let typo, let d = CTFontCopyTable(f, 0x4F532F32, []) as Data?, d[63] & 0x80 != 0 { return (typo[0], typo[1], typo[2]) }
        if let h = table("hhea", [4, 6, 8]), h[0] != 0 || h[1] != 0 { return (h[0], h[1], h[2]) }
        if let typo, typo[0] != 0 || typo[1] != 0 { return (typo[0], typo[1], typo[2]) }
        return (CTFontGetAscent(f), -CTFontGetDescent(f), CTFontGetLeading(f))
    }
    /// `20%` or `2`.
    private static func adjust(_ v: CGFloat, _ by: String?) -> CGFloat {
        guard let by = by?.trimmingCharacters(in: .whitespaces), !by.isEmpty else { return v }
        if by.hasSuffix("%") { return Double(by.dropLast()).map { (v * (1 + $0 / 100)).rounded() } ?? v }
        return Int(by).map { v + CGFloat($0) } ?? v
    }

    // MARK: Text

    struct Glyphs {
        var font: CTFont
        var glyphs: [CGGlyph]
        /// From the left of the first cell, on the baseline.
        var at: [CGPoint]
    }
    private struct Key: Hashable { var cells: [String], traits: Traits, hasRoom: Bool }
    private var shaped: [Key: [Glyphs]] = [:]

    /// Cells of one style as glyphs, each put where its cell is. `hasRoom`: the
    /// cell after them is empty, and a wide symbol may reach into it.
    func shape(_ cells: ArraySlice<String>, _ t: Traits, hasRoom: Bool) -> [Glyphs] {
        let key = Key(cells: Array(cells), traits: t, hasRoom: hasRoom)
        if let g = shaped[key] { return g }
        // A file has few words and says them often. Once in a while all is
        // forgotten, which costs a few milliseconds.
        if shaped.count > 20_000 { shaped.removeAll(keepingCapacity: true) }
        let g = made(key)
        shaped[key] = g
        return g
    }

    private func made(_ key: Key) -> [Glyphs] {
        var out: [Glyphs] = []
        var text: [UniChar] = [], cellOf: [Int] = []
        for (i, s) in key.cells.enumerated() {
            let isRoomy = i + 1 < key.cells.count ? key.cells[i + 1] == " " : key.hasRoom
            // Left out here, so that nothing joins across it.
            let isSymbol = s.unicodeScalars.first.map { Self.isSymbol($0) } == true
            if isSymbol, let g = symbol(s, key.traits, at: i, cells: isRoomy ? 2 : 1) { out.append(g) }
            let own = isSymbol ? [32] : Array(s.utf16)
            text += own
            cellOf += Array(repeating: i, count: own.count)
        }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: String(decoding: text, as: UTF16.self),
                                                                       attributes: [.font: faces[key.traits]!, .ligature: 1]))
        for run in CTLineGetGlyphRuns(line) as! [CTRun] {
            let n = CTRunGetGlyphCount(run)
            guard n > 0, let font = (CTRunGetAttributes(run) as NSDictionary)[kCTFontAttributeName] else { continue }
            var glyphs = [CGGlyph](repeating: 0, count: n), at = [CGPoint](repeating: .zero, count: n), from = [CFIndex](repeating: 0, count: n)
            CTRunGetGlyphs(run, CFRange(), &glyphs); CTRunGetPositions(run, CFRange(), &at); CTRunGetStringIndices(run, CFRange(), &from)
            var i = 0
            while i < n {
                // A character with its marks keeps them where they are to it.
                let c = cellOf[min(from[i], cellOf.count - 1)]
                var end = i + 1
                while end < n, cellOf[min(from[end], cellOf.count - 1)] == c { end += 1 }
                let shift = CGFloat(c * cell.width) - at[i].x
                for k in i..<end { at[k].x += shift }
                i = end
            }
            out.append(fitted(.init(font: font as! CTFont, glyphs: glyphs, at: at), key.cells, cellOf, from))
        }
        return out
    }

    /// Glyphs of a font that stood in for one that lacks them can be wider than
    /// their cells. Those are made smaller.
    private func fitted(_ g: Glyphs, _ cells: [String], _ cellOf: [Int], _ from: [CFIndex]) -> Glyphs {
        guard !faces.values.contains(where: { CFEqual($0, g.font) }), let first = from.first else { return g }
        let c = cellOf[min(first, cellOf.count - 1)], room = CGFloat((c + 1 < cells.count && cells[c + 1].isEmpty ? 2 : 1) * cell.width)
        var one = g.glyphs[0]
        let width = CTFontGetAdvancesForGlyphs(g.font, .horizontal, &one, nil, 1)
        guard width > room * 1.02 else {
            // In the middle of the cells it has.
            var g = g
            if width > 0 { for i in g.at.indices { g.at[i].x += (room - width) / 2 } }
            return g
        }
        return .init(font: CTFontCreateCopyWithAttributes(g.font, CTFontGetSize(g.font) * room / width, nil, nil), glyphs: g.glyphs, at: g.at)
    }

    /// Those that fonts for programmers have in the private areas of Unicode.
    /// The corners of status lines are drawn by `EditorBoxes`.
    static func isSymbol(_ s: Unicode.Scalar) -> Bool { (0xE000...0xF8FF).contains(s.value) || (0xF0000...0x10FFFD).contains(s.value) }

    /// A symbol as large as its room allows.
    private func symbol(_ s: String, _ t: Traits, at c: Int, cells: Int) -> Glyphs? {
        var units = Array(s.utf16), glyphs = [CGGlyph](repeating: 0, count: units.count)
        guard let font = ([faces[t], symbols].compactMap { $0 }.first { CTFontGetGlyphsForCharacters($0, &units, &glyphs, units.count) }) else { return nil }
        var g = glyphs[0]
        let box = CTFontGetBoundingRectsForGlyphs(font, .horizontal, &g, nil, 1)
        guard box.width > 0, box.height > 0 else { return nil }
        let room = CGSize(width: CGFloat(cells * cell.width), height: cells > 1 ? faceHeight : (2 * capHeight + faceHeight) / 3)
        let k = min(room.width / box.width, room.height / box.height, cells > 1 ? 1.3 : 1)
        let sized = CTFontCreateCopyWithAttributes(font, CTFontGetSize(font) * k, nil, nil)
        // In the middle of the line, and of its own cell unless it is wider.
        let x = max(0, (CGFloat(cell.width) - box.width * k) / 2) - box.minX * k
        let middle = CGFloat(baseline) - CGFloat(cell.height) / 2
        return .init(font: sized, glyphs: [g], at: [.init(x: CGFloat(c * cell.width) + x, y: middle - box.midY * k)])
    }
}
