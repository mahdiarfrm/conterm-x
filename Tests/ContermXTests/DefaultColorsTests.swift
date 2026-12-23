import Foundation
import Testing
@testable import ContermX

/// Conterm X's own two themes, and when they are used.
struct DefaultColorsTests {
    private static let themes = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("Resources/themes", isDirectory: true)

    private func theme(_ id: String) -> TerminalColors {
        TerminalColors(lines: ThemeCatalog.colorLines(forThemeID: id, in: [Self.themes]))
    }

    private func luminance(_ rgb: UInt32) -> Double {
        let c = [rgb >> 16 & 0xff, rgb >> 8 & 0xff, rgb & 0xff].map { v -> Double in
            let x = Double(v) / 255
            return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]
    }

    private func contrast(_ a: UInt32, _ b: UInt32) -> Double {
        let (high, low) = (max(luminance(a), luminance(b)), min(luminance(a), luminance(b)))
        return (high + 0.05) / (low + 0.05)
    }

    @Test(arguments: ThemeCatalog.ownThemes)
    func everyColourIsReadable(_ id: String) {
        let t = theme(id)
        #expect(t.palette.count == 16)
        #expect(contrast(t.foreground, t.background) >= 4.5)
        for (i, c) in t.palette where !(id == ThemeCatalog.darkDefault && i == 0) {
            #expect(contrast(c, t.background) >= 4.5, "\(id) \(i)")
        }
    }

    /// Over the blurred desktop too, with the worst window behind.
    @Test(arguments: ThemeCatalog.ownThemes)
    func everyColourIsReadableOverTheBlur(_ id: String) {
        let t = theme(id), behind = t.isLight ? TerminalSheet.darkestLight : TerminalSheet.brightestDark
        let cover = TerminalSheet.cover(light: t.isLight)
        func over(_ c: UInt32) -> UInt32 {
            [16, 8, 0].reduce(0) { $0 | UInt32((Double(c >> $1 & 0xff) * cover + behind * 255 * (1 - cover)).rounded()) << $1 }
        }
        for (i, c) in t.palette where !(id == ThemeCatalog.darkDefault && i == 0) {
            #expect(contrast(c, over(t.background)) >= 4.5, "\(id) \(i)")
        }
    }

    @Test func theTerminalIsSolidWhereABlurWouldNotSuitIt() {
        let dark = theme(ThemeCatalog.darkDefault), light = theme(ThemeCatalog.lightDefault)
        #expect(TerminalSheet.opacity(of: dark, light: false, isSolid: false) == TerminalSheet.cover(light: false))
        #expect(TerminalSheet.opacity(of: light, light: true, isSolid: false) == TerminalSheet.cover(light: true))
        #expect(TerminalSheet.opacity(of: dark, light: true, isSolid: false) == 1)
        #expect(TerminalSheet.opacity(of: dark, light: false, isSolid: true) == 1)
    }

    @Test func theDefaultIsWhiteOnBlack() {
        let dark = theme(ThemeCatalog.darkDefault)
        #expect(dark.background == 0 && dark.foreground == 0xffffff && dark.cursor == 0xffffff)
        #expect(!dark.isLight)
        #expect(theme(ThemeCatalog.lightDefault).isLight)
    }

    @Test func ownThemesAreListedFirst() {
        #expect(["Nord", "Conterm X Light", "Afterglow", "Conterm X"].sorted(by: ThemeCatalog.inOrder)
            == ["Conterm X", "Conterm X Light", "Afterglow", "Nord"])
    }

    @Test func ownThemesFollowMacOSAsAPair() {
        #expect(ThemeCatalog.slotSeed("Conterm X", light: true) == "Conterm X Light")
        #expect(ThemeCatalog.slotSeed("Conterm X Light", light: false) == "Conterm X")
        #expect(ThemeCatalog.slotSeed("Nord", light: true) == "Nord")
        #expect(ThemeCatalog.slotSeed(nil, light: true) == nil)
    }

    // MARK: - Upgrades: whose colours win

    private func withConfig(_ text: String, included: String = "", _ body: (String) -> Void) throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("colors-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try text.write(to: dir.appendingPathComponent("config"), atomically: true, encoding: .utf8)
        try included.write(to: dir.appendingPathComponent("other"), atomically: true, encoding: .utf8)
        body(dir.appendingPathComponent("config").path)
    }

    private func defaults(_ config: String) -> [String] {
        Ghostty.App.defaultColorLines(config: config, in: [Self.themes])
    }

    @Test(arguments: ["", "# theme = Nord\nfont-size = 14", "cursor-color = #ff0000", "theme ="])
    func aConfigWithoutColoursGetsTheDefault(_ text: String) throws {
        try withConfig(text) { path in
            #expect(defaults(path).contains("background = #000000"))
            #expect(Ghostty.App.firstwordText(colors: defaults(path)).contains("\nbackground = #000000\n"))
        }
    }

    @Test(arguments: ["theme = Nord", "background = #102030", "  palette = 1=#ff0000", "foreground=eeeeee"])
    func ownColoursAreLeftAlone(_ text: String) throws {
        try withConfig(text) { #expect(defaults($0).isEmpty) }
    }

    @Test func anOpacityOfOnesOwnIsSeen() throws {
        try withConfig("background-opacity = 0.7") {
            #expect(TerminalSheet.isSet(inConfig: $0))
            #expect(!TerminalColors.areSet(inConfig: $0))
        }
    }

    @Test func coloursOfAnIncludedConfigCount() throws {
        try withConfig("config-file = other", included: "background = #102030") { #expect(defaults($0).isEmpty) }
        try withConfig("config-file = other", included: "font-size = 14") { #expect(!defaults($0).isEmpty) }
    }

    /// The sample shows another app's config as libghostty would.
    @Test func aConfigsOwnColoursGoOverItsTheme() throws {
        try withConfig("background = #102030\ntheme = light:Conterm X Light,dark:Conterm X") { path in
            let c = TerminalColors.inConfig(path, light: true, themes: [Self.themes])
            #expect(c.background == 0x102030)
            #expect(c.foreground == 0x1c1c1e)
        }
    }

    @Test func includedFilesGoUnderTheMainConfigAndOverOthers() throws {
        try withConfig("background = #111111\nconfig-file = other", included: "background = #222222") { path in
            #expect(TerminalColors.inConfig(path, light: false, themes: [Self.themes]).background == 0x111111)
            #expect(TerminalColors.inConfig(path, light: false, includesFirst: false, themes: [Self.themes]).background == 0x222222)
        }
    }
}
