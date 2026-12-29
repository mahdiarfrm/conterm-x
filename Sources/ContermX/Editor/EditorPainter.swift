import AppKit
import CoreText
import CxNvim

/// Draws rows of cells into pictures.
@MainActor
final class EditorPainter {
    let font: EditorFont
    /// What the colours that Neovim doesn't name are.
    var colors = NvimScreen.Colors()
    var styles: (Int) -> NvimStyle = { _ in .init() }

    init(_ font: EditorFont) { self.font = font }

    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!
    private var made: [Int: CGColor] = [:]
    func color(_ rgb: Int) -> CGColor {
        if let c = made[rgb] { return c }
        let c = CGColor(colorSpace: Self.space, components: [CGFloat(rgb >> 16 & 255) / 255, CGFloat(rgb >> 8 & 255) / 255, CGFloat(rgb & 255) / 255, 1])!
        made[rgb] = c
        return c
    }
    var foreground: Int { colors.foreground ?? 0xE0E0E0 }
    var background: Int { colors.background ?? 0x1E1E1E }

    /// Styles of the view's own, whose numbers no style of Neovim has.
    static let quiet = -1, marked = -2
    static func own(_ id: Int) -> NvimStyle? {
        var s = NvimStyle()
        switch id {
        case quiet: s.isDim = true
        case marked: s.line = .single
        default: return nil
        }
        return s
    }

    /// Lines as text that the system lays out.
    func text(_ lines: [[NvimScreen.Cell]]) -> NSAttributedString {
        let out = NSMutableAttributedString(), row = NSMutableParagraphStyle()
        row.minimumLineHeight = font.cellSize.height; row.maximumLineHeight = font.cellSize.height
        row.lineBreakMode = .byCharWrapping
        for (i, line) in lines.enumerated() {
            if i > 0 { out.append(NSAttributedString(string: "\n")) }
            for r in Self.runs(line, []) {
                let s = styles(r.style), look = look(s)
                var traits: EditorFont.Traits = []
                if s.isBold { traits.insert(.bold) }
                if s.isItalic { traits.insert(.italic) }
                var a: [NSAttributedString.Key: Any] = [.font: font.text(traits), .foregroundColor: NSColor(cgColor: color(look.text)) ?? .textColor]
                if let g = look.ground { a[.backgroundColor] = NSColor(cgColor: color(g)) }
                if s.line != nil { a[.underlineStyle] = NSUnderlineStyle.single.rawValue }
                if s.isStruck { a[.strikethroughStyle] = NSUnderlineStyle.single.rawValue }
                out.append(NSAttributedString(string: line[r.cells].map(\.text).joined(), attributes: a))
            }
        }
        out.addAttribute(.paragraphStyle, value: row, range: NSRange(location: 0, length: out.length))
        return out
    }

    /// The colours a style comes out with. A nil background is the editor's own,
    /// which lies behind everything.
    func look(_ s: NvimStyle) -> (text: Int, ground: Int?) {
        let f = s.foreground ?? foreground
        if s.isReversed { return (s.background ?? background, f) }
        return (f, s.background == background && s.blend == 0 ? nil : s.background)
    }

    /// What a whole window lies on, if its corners agree: a sidebar, or what a
    /// plugin puts over everything else to dim it.
    func ground(of g: NvimScreen.Grid) -> CGColor? {
        guard let a = g.rows.first?.cells, let b = g.rows.last?.cells, let first = a.first, let second = a.last, let third = b.first, let fourth = b.last else { return nil }
        let s = styles(first.style), ground = look(s).ground
        guard [second, third, fourth].allSatisfy({ let o = styles($0.style); return look(o).ground == ground && o.blend == s.blend }) else { return nil }
        return ground.flatMap { color($0).copy(alpha: 1 - CGFloat(s.blend) / 100) }
    }

    /// The same cells in one style, as for the cursor.
    func picture(_ cells: [NvimScreen.Cell], in style: NvimStyle) -> CGImage? {
        let usual = styles
        defer { styles = usual }
        styles = { _ in style }
        return picture(cells)
    }

    /// `hidden` are cells that lie under something else.
    func picture(_ cells: [NvimScreen.Cell], hidden: [Range<Int>] = []) -> CGImage? {
        let w = CGFloat(font.cell.width), h = CGFloat(font.cell.height)
        guard !cells.isEmpty, let g = CGContext(data: nil, width: cells.count * font.cell.width, height: font.cell.height, bitsPerComponent: 8, bytesPerRow: 0, space: Self.space,
                                                bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        g.setAllowsFontSubpixelQuantization(false)
        g.setShouldSmoothFonts(false)
        var isEmpty = true
        let runs = Self.runs(cells, hidden)
        // All grounds first: a letter may reach into the next cell.
        for r in runs {
            let s = styles(r.style)
            guard let ground = look(s).ground else { continue }
            g.setFillColor(color(ground))
            if s.blend > 0 { g.setAlpha(1 - CGFloat(s.blend) / 100) }
            g.fill(CGRect(x: CGFloat(r.cells.lowerBound) * w, y: 0, width: CGFloat(r.cells.count) * w, height: h))
            g.setAlpha(1)
            isEmpty = false
        }
        for r in runs {
            let s = styles(r.style)
            guard !s.isConcealed else { continue }
            let look = look(s)
            if write(cells, r.cells, s, look.text, g) { isEmpty = false }
        }
        return isEmpty ? nil : g.makeImage()
    }

    /// Cells beside each other with the same style.
    static func runs(_ cells: [NvimScreen.Cell], _ hidden: [Range<Int>]) -> [(cells: Range<Int>, style: Int)] {
        var out: [(Range<Int>, Int)] = [], i = 0
        while i < cells.count {
            if let h = hidden.first(where: { $0.contains(i) }) { i = h.upperBound; continue }
            var end = i + 1
            while end < cells.count, cells[end].style == cells[i].style, !hidden.contains(where: { $0.contains(end) }) { end += 1 }
            out.append((i..<end, cells[i].style))
            i = end
        }
        return out
    }

    private func write(_ cells: [NvimScreen.Cell], _ run: Range<Int>, _ s: NvimStyle, _ rgb: Int, _ g: CGContext) -> Bool {
        let w = CGFloat(font.cell.width), h = CGFloat(font.cell.height), base = h - CGFloat(font.baseline)
        var traits: EditorFont.Traits = []
        if s.isBold { traits.insert(.bold) }
        if s.isItalic { traits.insert(.italic) }
        g.setFillColor(color(rgb))
        g.setStrokeColor(color(rgb))
        if s.isDim { g.setAlpha(0.6) }
        defer { g.setAlpha(1) }
        var hasDrawn = false, i = run.lowerBound
        // Words by themselves: they come back, whole lines seldom do. Something
        // of a font that joins letters never joins them across a space.
        while i < run.upperBound {
            if cells[i].text == " " || cells[i].text.isEmpty { i += 1; continue }
            if EditorBoxes.has(cells[i].text) {
                EditorBoxes.draw(cells[i].text, g, x: CGFloat(i) * w, width: w, height: h, line: CGFloat(font.line.thickness))
                hasDrawn = true
                i += 1
                continue
            }
            var end = i + 1
            while end < run.upperBound, cells[end].text != " ", !EditorBoxes.has(cells[end].text) { end += 1 }
            let hasRoom = end >= cells.count || cells[end].text == " "
            g.saveGState()
            g.translateBy(x: CGFloat(i) * w, y: base)
            for part in font.shape(cells[i..<end].map(\.text)[...], traits, hasRoom: hasRoom) { CTFontDrawGlyphs(part.font, part.glyphs, part.at, part.glyphs.count, g) }
            g.restoreGState()
            hasDrawn = true
            i = end
        }
        let x = CGFloat(run.lowerBound) * w, width = CGFloat(run.count) * w
        if let l = s.line {
            g.setStrokeColor(color(s.special ?? rgb))
            g.setFillColor(color(s.special ?? rgb))
            underline(l, g, x, width)
            hasDrawn = true
        }
        if s.isStruck {
            g.setFillColor(color(rgb))
            g.fill(CGRect(x: x, y: h - CGFloat(font.line.strike + font.line.thickness), width: width, height: CGFloat(font.line.thickness)))
            hasDrawn = true
        }
        return hasDrawn
    }

    private func underline(_ l: NvimStyle.Line, _ g: CGContext, _ x: CGFloat, _ width: CGFloat) {
        let t = CGFloat(font.line.thickness), w = CGFloat(font.cell.width), y = CGFloat(font.cell.height - font.line.underline) - t
        switch l {
        case .single: g.fill(CGRect(x: x, y: max(0, y), width: width, height: t))
        case .double:
            let low = max(0, y - t)
            g.fill(CGRect(x: x, y: low, width: width, height: t))
            g.fill(CGRect(x: x, y: low + 2 * t, width: width, height: t))
        case .dots, .dashes:
            let on = l == .dots ? t : (w / 2).rounded(), step = l == .dots ? 2 * t : w
            var at = x
            while at < x + width { g.fill(CGRect(x: at, y: max(0, y), width: min(on, x + width - at), height: t)); at += step }
        case .curl:
            // One wave for each cell, so that it goes on into the next run.
            let high = max(t, min(CGFloat(font.cell.height) / 14, y + t)), middle = max(high + t / 2, y + t / 2)
            g.saveGState()
            g.clip(to: CGRect(x: x, y: 0, width: width, height: CGFloat(font.cell.height)))
            g.setLineWidth(t)
            g.move(to: .init(x: x, y: middle))
            var at = x
            while at < x + width {
                g.addCurve(to: .init(x: at + w / 2, y: middle), control1: .init(x: at + w / 6, y: middle + high * 1.7), control2: .init(x: at + w / 3, y: middle + high * 1.7))
                g.addCurve(to: .init(x: at + w, y: middle), control1: .init(x: at + w * 2 / 3, y: middle - high * 1.7), control2: .init(x: at + w * 5 / 6, y: middle - high * 1.7))
                at += w
            }
            g.strokePath()
            g.restoreGState()
        }
    }
}
