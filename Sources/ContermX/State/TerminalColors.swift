import SwiftUI

/// The colours of a theme or of a config file: what decides whether the
/// default ones apply, and what the welcome's sample is drawn in.
struct TerminalColors: Equatable {
    var background: UInt32 = 0
    var foreground: UInt32 = 0xffffff
    var cursor: UInt32?
    /// The 16 ANSI colours that are set.
    var palette: [Int: UInt32] = [:]

    init(lines: [String]) {
        for line in lines {
            guard let (key, value) = Self.split(line) else { continue }
            switch key {
            case "background": background = Self.rgb(value) ?? background
            case "foreground": foreground = Self.rgb(value) ?? foreground
            case "cursor-color": cursor = Self.rgb(value) ?? cursor
            case "palette":
                guard let (index, color) = Self.split(value), let i = Int(index), let c = Self.rgb(color) else { continue }
                palette[i] = c
            default: break
            }
        }
    }

    var isLight: Bool {
        let r = background >> 16 & 0xff, g = background >> 8 & 0xff, b = background & 0xff
        return 2126 * r + 7152 * g + 722 * b > 1_275_000
    }

    func ansi(_ i: Int) -> Color { Color(rgb: palette[i] ?? foreground) }

    // MARK: - Config files

    /// Whether a config, or a file it includes, picks a theme or colours. A
    /// cursor or selection colour alone goes over the default ones.
    static func areSet(inConfig path: String) -> Bool {
        sets(["theme", "background", "foreground", "palette"], inConfig: path)
    }

    static func sets(_ keys: Set<String>, inConfig path: String) -> Bool {
        settings(inConfig: path).contains { keys.contains($0.key) }
    }

    /// As a config's terminal looks: its theme with its own colours over it,
    /// whichever comes first in the file, as libghostty has it.
    static func inConfig(_ path: String, light: Bool, includesFirst: Bool = true,
                         themes: [URL] = ThemeCatalog.themeDirectories()) -> TerminalColors {
        let all = settings(inConfig: path, includesFirst: includesFirst)
        let theme = all.last { $0.key == "theme" }.map { themeName($0.value, light: light) }
        // Without a theme, Ghostty's own colours, which are ours on grey.
        let base = theme.map { ThemeCatalog.colorLines(forThemeID: $0, in: themes) }
            ?? ThemeCatalog.colorLines(forThemeID: ThemeCatalog.darkDefault, in: themes) + ["background = #282c34"]
        return TerminalColors(lines: base + all.map { "\($0.key) = \($0.value)" })
    }

    /// `light:A,dark:B` names one for each appearance.
    static func themeName(_ value: String, light: Bool) -> String {
        for part in value.split(separator: ",") {
            let side = part.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if side.count == 2, side[0] == (light ? "light" : "dark") { return side[1] }
        }
        return value
    }

    private static let keys: Set = ["theme", "background", "foreground", "cursor-color", "palette", "background-opacity"]
    /// Every setting of these with a value, in the order they are read: a file
    /// before those it includes, except the main config (`loadContermConfig`).
    static func settings(_ keys: Set<String> = keys, inConfig path: String, includesFirst: Bool = true, seen: Set<String> = []) -> [(key: String, value: String)] {
        guard !seen.contains(path), let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        let included = Ghostty.App.configFileIncludes(in: path)
            .flatMap { settings(keys, inConfig: $0.path, includesFirst: false, seen: seen.union([path])) }
        let own: [(key: String, value: String)] = text.split(whereSeparator: \.isNewline).compactMap { line in
            guard let (key, value) = split(String(line)), !key.hasPrefix("#"), !value.isEmpty, keys.contains(key) else { return nil }
            return (key, value)
        }
        return includesFirst ? included + own : own + included
    }

    private static func split(_ line: String) -> (String, String)? {
        guard let eq = line.firstIndex(of: "=") else { return nil }
        let value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
        return (line[..<eq].trimmingCharacters(in: .whitespaces), value.trimmingCharacters(in: CharacterSet(charactersIn: "\"")))
    }

    private static func rgb(_ hex: String) -> UInt32? {
        let digits = hex.hasPrefix("#") ? hex.dropFirst() : Substring(hex)
        return digits.count == 6 ? UInt32(digits, radix: 16) : nil
    }
}

extension Color {
    init(rgb: UInt32) {
        self.init(.sRGB, red: Double(rgb >> 16 & 0xff) / 255, green: Double(rgb >> 8 & 0xff) / 255,
                  blue: Double(rgb & 0xff) / 255)
    }
}
