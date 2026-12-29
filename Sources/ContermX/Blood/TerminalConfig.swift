import CoreText
import Foundation

/// What the config files say of a terminal. They are Ghostty's in form and names, so that one file
/// does for either engine; what this one has no use for is left out.
struct TerminalConfig {
    typealias Line = (key: String, value: String)

    /// Where a terminal's text stops, in points.
    struct Padding: Equatable { var left = 2.0, right = 2.0, top = 2.0, bottom = 2.0 }
    enum Cursor: UInt32 { case block, bar, underline }
    enum OptionIsAlt: UInt32 { case neither, both, left, right }

    /// The first is the font, the rest are asked for what it lacks.
    var families: [String] = []
    var size = 13.0
    var wider: String?, higher: String?
    var features: [String] = []
    var padding = Padding()
    var opacity = 1.0
    var contrast = 1.0
    var cursor = Cursor.block
    var cursorBlinks = true
    var copiesSelection = false
    var optionIsAlt = OptionIsAlt.neither
    var isClipboardWritable = true
    var asksBeforePaste = true
    var scroll = (precise: 1.0, notch: 3.0)
    /// Behind the window, in points.
    var blur = 0
    var history = 50_000_000
    var inherit = Ghostty.App.InheritWorkingDirectory()
    var keys = Keybinds()
    var colors = Colors()

    /// Later lines win. A theme is what the colours go over, wherever its line stands.
    init(lines: [Line], isLight: Bool = false, theme: (String) -> [String] = Self.theme) {
        if let name = lines.last(where: { $0.key == "theme" && !$0.value.isEmpty })?.value {
            for l in theme(TerminalColors.themeName(name, light: isLight)).compactMap(Self.line) { colors.take(l) }
        }
        for l in lines { take(l) }
    }

    /// One of the catalogue's, or a file of the user's own.
    static func theme(_ name: String) -> [String] {
        guard name.hasPrefix("/") || name.hasPrefix("~/") else { return ThemeCatalog.colorLines(forThemeID: name) }
        let text = try? String(contentsOfFile: (name as NSString).expandingTildeInPath, encoding: .utf8)
        return text?.components(separatedBy: .newlines) ?? []
    }

    private mutating func take(_ l: Line) {
        let (key, v) = l, number = Double(v), isOn = v != "false"
        // An empty value takes back what was said before.
        func many(_ all: inout [String]) { if v.isEmpty { all = [] } else { all.append(v) } }
        switch key {
        case "font-family": many(&families)
        case "font-feature": many(&features)
        case "font-size": size = number.map { min(max($0, 4), 200) } ?? size
        case "adjust-cell-width": wider = v.isEmpty ? nil : v
        case "adjust-cell-height": higher = v.isEmpty ? nil : v
        case "window-padding-x": (padding.left, padding.right) = Self.pair(v) ?? (padding.left, padding.right)
        case "window-padding-y": (padding.top, padding.bottom) = Self.pair(v) ?? (padding.top, padding.bottom)
        case "background-opacity": opacity = number.map { min(max($0, 0), 1) } ?? opacity
        case "minimum-contrast": contrast = number.map { min(max($0, 1), 21) } ?? contrast
        case "cursor-style": cursor = v == "bar" ? .bar : v == "underline" ? .underline : .block
        case "cursor-style-blink": cursorBlinks = isOn
        case "copy-on-select": copiesSelection = v == "clipboard" || v == "true"
        case "macos-option-as-alt": optionIsAlt = ["true": .both, "left": .left, "right": .right][v] ?? .neither
        case "clipboard-write": isClipboardWritable = v != "deny"
        case "clipboard-paste-protection": asksBeforePaste = isOn
        case "mouse-scroll-multiplier": takeScroll(v)
        case "background-blur": blur = v == "true" ? 20 : Int(v) ?? 0
        case "scrollback-limit", "scrollback-limit-bytes": history = Int(v) ?? history
        case "window-inherit-working-directory": inherit.window = isOn
        case "tab-inherit-working-directory": inherit.tab = isOn
        case "split-inherit-working-directory": inherit.split = isOn
        case "keybind": keys.take(v)
        default: colors.take(l)
        }
    }

    private mutating func takeScroll(_ v: String) {
        for part in v.split(separator: ",") {
            let side = part.split(separator: ":").map { $0.trimmingCharacters(in: .whitespaces) }
            guard let n = side.last.flatMap(Double.init).map({ min(max($0, 0.01), 100) }) else { continue }
            if side.count == 1 || side[0] == "precision" { scroll.precise = n }
            if side.count == 1 || side[0] == "discrete" { scroll.notch = n }
        }
    }

    /// `8` for both sides or `8,4` for each.
    private static func pair(_ v: String) -> (Double, Double)? {
        let n = v.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }.map { max(0, $0) }
        return n.isEmpty ? nil : (n[0], n.count > 1 ? n[1] : n[0])
    }

    /// One line of a file. Nil for a comment and for what isn't a setting.
    static func line(_ raw: String) -> Line? {
        let s = raw.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty, !s.hasPrefix("#") else { return nil }
        guard let eq = s.firstIndex(of: "=") else { return (s, "") }
        var v = s[s.index(after: eq)...].trimmingCharacters(in: .whitespaces)
        if v.count >= 2, v.hasPrefix("\""), v.hasSuffix("\"") { v = String(v.dropFirst().dropLast()) }
        return (s[..<eq].trimmingCharacters(in: .whitespaces), v)
    }
    static func lines(_ text: String) -> [Line] { text.split(whereSeparator: \.isNewline).compactMap { line(String($0)) } }
}

extension TerminalConfig {
    struct Colors: Equatable {
        /// Xcode's dark theme, which is where Ghostty starts too when there's no theme at all.
        var ansi: [UInt32] = [0x1d1f21, 0xcc6666, 0xb5bd68, 0xf0c674, 0x81a2be, 0xb294bb, 0x8abeb7, 0xc5c8c6,
                              0x666666, 0xd54e53, 0xb9ca4a, 0xe7c547, 0x7aa6da, 0xc397d8, 0x70c0b1, 0xeaeaea]
        var text: UInt32 = 0xffffff, ground: UInt32 = 0x282c34
        var cursor: UInt32?, underCursor: UInt32?
        var selection: UInt32?, selected: UInt32?
        var match: UInt32 = 0xffe082, shownMatch: UInt32 = 0xf2a57e

        mutating func take(_ l: Line) {
            let c = TerminalColors.rgb(l.value)
            switch l.key {
            case "foreground": text = c ?? text
            case "background": ground = c ?? ground
            case "cursor-color": cursor = c
            case "cursor-text": underCursor = c
            case "selection-background": selection = c
            case "selection-foreground": selected = c
            case "search-background": match = c ?? match
            case "search-selected-background": shownMatch = c ?? shownMatch
            case "palette":
                let part = l.value.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                if part.count == 2, let i = Int(part[0]), ansi.indices.contains(i), let c = TerminalColors.rgb(part[1]) { ansi[i] = c }
            default: break
            }
        }

        var isLight: Bool { TerminalColors(lines: ["background = #" + String(ground, radix: 16).leftPadded(6)]).isLight }

        /// In the order of `cbp_set_colors`. What is not set of a selection is the text's two colours
        /// the other way round.
        var bytes: [UInt8] {
            (ansi + [text, ground, cursor ?? text, underCursor ?? ground, selection ?? text, match, shownMatch, text, selected ?? ground])
                .flatMap { [UInt8(truncatingIfNeeded: $0 >> 16), UInt8(truncatingIfNeeded: $0 >> 8), UInt8(truncatingIfNeeded: $0)] }
        }
    }
}

private extension String {
    func leftPadded(_ n: Int) -> String { String(repeating: "0", count: max(0, n - count)) + self }
}
