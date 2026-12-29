import AppKit
@testable import ContermX
@testable import CxNvim
import Testing

@MainActor @Suite struct EditorDrawingTests {
    private func painter(_ size: Double = 13, scale: CGFloat = 2) -> EditorPainter {
        let p = EditorPainter(EditorFont(.init(family: nil, size: size, scale: scale)))
        p.colors = .init(foreground: 0xFFFFFF, background: 0x000000, special: 0xFF0000)
        return p
    }
    /// The picture as numbers, with how much of each pixel is covered.
    private func cover(_ i: CGImage) -> [[UInt8]] {
        var d = [UInt8](repeating: 0, count: i.width * i.height)
        let g = CGContext(data: &d, width: i.width, height: i.height, bitsPerComponent: 8, bytesPerRow: i.width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue)!
        g.draw(i, in: CGRect(x: 0, y: 0, width: i.width, height: i.height))
        return (0..<i.height).map { Array(d[$0 * i.width..<($0 + 1) * i.width]) }
    }
    private func cells(_ s: String, _ style: Int = 0) -> [NvimScreen.Cell] { s.map { .init(String($0), style) } }

    /// The terminal engine has these for the font it brings along.
    @Test func cellsAreThoseOfTheTerminal() {
        #expect(EditorFont(.init(family: nil, size: 13, scale: 2)).cell == (16, 34))
        #expect(EditorFont(.init(family: nil, size: 13, scale: 1)).cell == (8, 17))
        let taller = EditorFont(.init(family: nil, size: 13, scale: 2, higher: "20%"))
        #expect(taller.cell == (16, 41) && taller.baseline > EditorFont(.init(family: nil, size: 13, scale: 2)).baseline)
    }

    @Test func aRowIsAsWideAsItsCells() throws {
        let p = painter(), i = try #require(p.picture(cells("let a = 1")))
        #expect(i.width == 9 * p.font.cell.width && i.height == p.font.cell.height)
        // Nothing to see needs no picture.
        #expect(p.picture(cells("     ")) == nil)
    }

    /// Frames are closed, whatever the height of a line.
    @Test(arguments: [11.0, 13, 17]) func linesMeetAtTheEdges(size: Double) throws {
        for scale in [1.0, 2.0] {
            let p = painter(size, scale: CGFloat(scale)), w = p.font.cell.width, h = p.font.cell.height
            func edges(_ s: String) throws -> [Bool] {
                let c = cover(try #require(p.picture(cells(s))))
                return [c.contains { $0[0] > 0 }, c.contains { $0[w - 1] > 0 }, c[0].contains { $0 > 0 }, c[h - 1].contains { $0 > 0 }]
            }
            for (s, e) in [("─", [1, 1, 0, 0]), ("│", [0, 0, 1, 1]), ("┌", [0, 1, 0, 1]), ("┘", [1, 0, 1, 0]), ("┼", [1, 1, 1, 1]), ("╭", [0, 1, 0, 1]), ("╯", [1, 0, 1, 0]),
                           ("╔", [0, 1, 0, 1]), ("╬", [1, 1, 1, 1]), ("╤", [1, 1, 0, 1]), ("╟", [0, 1, 1, 1]), ("┃", [0, 0, 1, 1]), ("┻", [1, 1, 1, 0]), ("█", [1, 1, 1, 1]), ("▌", [1, 0, 1, 1])] {
                #expect(try edges(s) == e.map { $0 == 1 }, "\(s) at \(size)×\(scale)")
            }
        }
    }

    /// A light corner and the lines beside it are one line without a gap.
    @Test func aCornerIsClosed() throws {
        let p = painter(), w = p.font.cell.width
        for s in ["┌", "╔", "┏", "╒", "╓"] {
            let c = cover(try #require(p.picture(cells(s))))
            // From the left edge of what goes down, the top line has no hole.
            let top = c.first { $0.contains { $0 > 0 } }!, first = top.firstIndex { $0 > 0 }!
            #expect(top[first..<w].allSatisfy { $0 > 0 }, "\(s)")
            #expect(c.last![first..<w].contains { $0 > 0 }, "\(s)")
        }
    }

    @Test func styles() throws {
        let p = painter()
        p.styles = { [1: { var s = NvimStyle(); s.background = 0x336699; return s }(), 2: { var s = NvimStyle(); s.isReversed = true; return s }(),
                      3: { var s = NvimStyle(); s.background = 0; return s }(), 4: { var s = NvimStyle(); s.background = 0xFFFFFF; s.blend = 50; return s }(),
                      5: { var s = NvimStyle(); s.line = .curl; return s }()][$0] ?? .init() }
        #expect(p.look(p.styles(2)) == (0, 0xFFFFFF))
        // The editor's own ground is behind the rows, and may let the desktop
        // through.
        #expect(p.look(p.styles(3)).ground == nil && p.picture(cells("  ", 3)) == nil)
        #expect(cover(try #require(p.picture(cells("  ", 1)))).allSatisfy { $0.allSatisfy { $0 == 255 } })
        #expect(cover(try #require(p.picture(cells("  ", 4))))[5].allSatisfy { (126...129).contains($0) })
        #expect(cover(try #require(p.picture(cells("  ", 5)))).suffix(12).contains { $0.contains { $0 > 0 } })
    }

    /// What lies under a window isn't drawn: it would shine through.
    @Test func coveredCellsAreLeftOut() throws {
        let p = painter(), w = p.font.cell.width, c = cover(try #require(p.picture(cells("████████"), hidden: [2..<4, 6..<9])))[3]
        #expect((0..<8).map { c[$0 * w + 2] > 0 } == [true, true, false, false, true, true, false, false])
        #expect(p.picture(cells("ab"), hidden: [0..<2]) == nil)
    }

    /// Wide characters, marks, joined letters and symbols stay in their cells.
    @Test func everythingIsPutWhereItsCellIs() throws {
        let p = painter(), w = CGFloat(p.font.cell.width)
        let g = p.font.shape(["a", "漢", "", "b", "e\u{301}", "\u{F07B}", " ", "x"][...], [], hasRoom: true)
        let xs = g.flatMap { $0.at.map(\.x) }
        #expect(xs.contains(0) && xs.contains(3 * w) && xs.contains(7 * w))
        let arrow = p.font.shape(["a", "-", ">", "b"][...], [], hasRoom: true).flatMap { $0.at.map(\.x) }
        #expect(arrow.max() == 3 * w && arrow.min() == 0)
        // An icon has the room of the empty cell beside it, and no more.
        let icon = try #require(p.picture(cells("\u{F07B}  ")).map(cover)), alone = try #require(p.picture(cells("\u{F07B}xx")).map(cover))
        func width(_ c: [[UInt8]], _ upTo: Int) -> Int { (0..<upTo).last { x in c.contains { $0[x] > 40 } } ?? 0 }
        #expect(width(icon, Int(3 * w)) < Int(2 * w) && width(alone, Int(w)) < Int(w))
    }

    /// To be looked at: `CX_TEST_PICTURES` names a folder.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CX_TEST_PICTURES"] != nil)) func aPicture() throws {
        let p = painter(13)
        var s: [Int: NvimStyle] = [:]
        for (i, c) in [0xE0E0E0, 0xC4A7E7, 0x9CCFD8, 0xF6C177, 0xEB6F92, 0x6E6A86].enumerated() { var x = NvimStyle(); x.foreground = c; s[i] = x }
        s[1]!.isBold = true; s[5]!.isItalic = true
        s[6] = { var x = NvimStyle(); x.background = 0x403D52; x.foreground = 0xFFFFFF; return x }()
        s[7] = { var x = NvimStyle(); x.line = .curl; x.special = 0xEB6F92; return x }()
        s[8] = { var x = NvimStyle(); x.line = .double; x.isStruck = true; return x }()
        s[9] = { var x = NvimStyle(); x.foreground = 0x403D52; return x }()
        p.styles = { s[$0] ?? .init() }
        func row(_ parts: [(String, Int)]) -> [NvimScreen.Cell] {
            parts.flatMap { t, style in t.flatMap { c -> [NvimScreen.Cell] in
                let isWide = c.unicodeScalars.first.map { (0x1100...0xD7FF).contains($0.value) && !(0x2000...0x2E7F).contains($0.value) || $0.properties.isEmojiPresentation } == true
                return isWide ? [.init(String(c), style), .init("", style)] : [.init(String(c), style)]
            } }
        }
        let rows = [
            row([("func ", 1), ("main", 2), ("() -> ", 0), ("Int", 3), (" { ", 0), ("// a note != === => <= |> www", 5)]),
            row([("\u{F07B}  Sources  \u{E62B} init.lua  \u{F09B} \u{F0E7}x", 2), (" 漢字 e\u{301} 👩‍💻 ✓ ● ★ → ⌘", 0)]),
            row([("╭──────────╮ ┌──┬──┐ ╔══╦══╗ ┏━━┳━━┓ ╒══╤══╕ ╓──╥──╖", 5)]),
            row([("│", 5), (" rounded  ", 0), ("│ │  │  │ ║  ║  ║ ┃  ┃  ┃ │  │  │ ║  ║  ║", 5)]),
            row([("├──────────┤ ├──┼──┤ ╠══╬══╣ ┣━━╋━━┫ ╞══╪══╡ ╟──╫──╢", 5)]),
            row([("╰──────────╯ └──┴──┘ ╚══╩══╝ ┗━━┻━━┛ ╘══╧══╛ ╙──╨──╜", 5)]),
            row([("▁▂▃▄▅▆▇█ ▏▎▍▌▋▊▉█ ░▒▓ ▖▗▘▙▚▛▜▝▞▟ ⠋⠙⠹⠸⠼⠴⠦⠧ ┄┅┆┇┈┉╌╍ ╱╲╳", 0)]),
            row([("\u{E0B6}", 9), (" NORMAL ", 6), ("\u{E0B0}", 9), (" wrong ", 7), (" gone ", 8), ("\u{E0B2}", 9), (" 12:4 ", 6), ("\u{E0B4}", 9), (" \u{E0B8}\u{E0BA}\u{E0BC}\u{E0BE} \u{E0B1}\u{E0B3}\u{E0B5}\u{E0B7}", 0)]),
        ]
        let w = 64 * p.font.cell.width, h = p.font.cell.height
        let g = CGContext(data: nil, width: w, height: h * rows.count, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        g.setFillColor(p.color(0x191724)); g.fill(CGRect(x: 0, y: 0, width: w, height: h * rows.count))
        for (i, r) in rows.enumerated() { if let c = p.picture(r) { g.draw(c, in: CGRect(x: 0, y: (rows.count - 1 - i) * h, width: c.width, height: h)) } }
        let to = URL(fileURLWithPath: ProcessInfo.processInfo.environment["CX_TEST_PICTURES"]! + "/drawing.png")
        try NSBitmapImageRep(cgImage: g.makeImage()!).representation(using: .png, properties: [:])!.write(to: to)
    }
}
