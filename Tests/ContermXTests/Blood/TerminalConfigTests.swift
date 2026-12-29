import AppKit
import Testing
@testable import ContermX

/// The config files are Ghostty's in form; here they are read by the app itself.
@MainActor struct TerminalConfigTests {
    private func read(_ text: String, theme: @escaping (String) -> [String] = { _ in [] }) -> TerminalConfig {
        TerminalConfig(lines: TerminalConfig.lines(text), theme: theme)
    }

    @Test func aLine() {
        let all = TerminalConfig.lines("# no\n\n font-family =  \"Fira Code\" \nfont-size=14\nbold-is-bright\nkeybind = super+==increase_font_size:1")
        #expect(all.map(\.key) == ["font-family", "font-size", "bold-is-bright", "keybind"])
        #expect(all.map(\.value) == ["Fira Code", "14", "", "super+==increase_font_size:1"])
    }

    @Test func laterLinesWinAndAnEmptyOneTakesBack() {
        let c = read("cursor-style = bar\ncursor-style = underline\nfont-family = A\nfont-family =\nfont-family = B\nfont-family = C\nfont-size = none")
        #expect(c.cursor == .underline && c.families == ["B", "C"] && c.size == 13)
    }

    @Test func numbersInTheirForms() {
        let c = read("window-padding-x = 6\nwindow-padding-y = 40,6\nmouse-scroll-multiplier = precision:0.5,discrete:2\nbackground-blur = true\nbackground-opacity = 7\nwindow-inherit-working-directory = false")
        #expect(c.padding == .init(left: 6, right: 6, top: 40, bottom: 6))
        #expect(c.scroll == (0.5, 2) && c.blur == 20 && c.opacity == 1)
        #expect(!c.inherit.window && c.inherit.tab && c.inherit.split)
        #expect(read("mouse-scroll-multiplier = 3").scroll == (3, 3))
    }

    @Test func coloursGoOverTheTheme() {
        let c = read("background = #112233\ntheme = Some\npalette = 1=#ff0000\npalette = 300=#00ff00") { $0 == "Some" ? ["background = #000000", "foreground = #abcdef", "cursor-color = #010203"] : [] }
        #expect(c.colors.ground == 0x112233 && c.colors.text == 0xabcdef && c.colors.ansi[1] == 0xff0000)
        #expect(c.colors.bytes.count == 75 && Array(c.colors.bytes[54..<57]) == [1, 2, 3])
        #expect(!c.colors.isLight && read("background = #fafafa").colors.isLight)
    }

    @Test func triggers() throws {
        #expect(Keybinds.trigger("ctrl+a") == .init(mods: NSEvent.ModifierFlags.control.rawValue, key: "a"))
        #expect(Keybinds.trigger("performable:super+shift+left")?.key == "arrow_left")
        #expect(Keybinds.trigger("super++")?.key == "+")
        #expect(Keybinds.trigger("ctrl+a>b") == nil && Keybinds.trigger("a+b") == nil)
        let k = read("keybind = super+==increase_font_size:1\nkeybind = ctrl+a=text:\\x01\nkeybind = ctrl+a=unbind").keys
        #expect(k.actions == [.init(mods: NSEvent.ModifierFlags.command.rawValue, key: "="): "increase_font_size:1"])
        #expect(read("keybind = ctrl+a=ignore\nkeybind = clear").keys.actions.isEmpty)
    }

    /// The app's own lines, which stand between the defaults and the user's.
    @Test func whatTheAppAdds() {
        let c = read(Ghostty.App.firstwordText() + "\n" + Ghostty.App.lastwordText())
        #expect(c.optionIsAlt == .both && c.copiesSelection && c.padding.top == Double(Glass.paneTop))
        #expect(read(Ghostty.App.firstwordText() + "\nmacos-option-as-alt = false\n" + Ghostty.App.lastwordText()).optionIsAlt == .neither)
        for (i, letter) in "abcdefghijklmnopqrstuvwxyz".enumerated() {
            #expect(c.keys.actions[.init(mods: NSEvent.ModifierFlags.control.rawValue, key: String(letter))] == String(format: "text:\\x%02x", i + 1))
        }
    }

    @Test func includedFilesComeFirst() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cx-config-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        for (name, text) in ["config": "config-file = a.conf\nfont-size = 20", "a.conf": "config-file = b.conf\nfont-size = 10\ncursor-style = bar", "b.conf": "cursor-style = underline"] {
            try text.write(to: dir.appendingPathComponent(name), atomically: true, encoding: .utf8)
        }
        let c = TerminalConfig(lines: Ghostty.App.userLines(dir.appendingPathComponent("config").path))
        #expect(c.size == 20 && c.cursor == .underline)
    }

    @Test func textWithEscapes() {
        #expect(Ghostty.SurfaceController.unescaped("a\\x1b\\n\\\\\\t") == [0x61, 0x1b, 0x0a, 0x5c, 0x09])
        #expect(Ghostty.SurfaceController.unescaped("é\\x0") == Array("é".utf8) + [0x00])
    }
}
