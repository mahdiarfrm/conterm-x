import AppKit
import CBloodPane

/// AppKit's keys in the library's terms.
enum PaneKeys {
    /// By key code, as these are the same with every keyboard layout: the config's name for it and the library's number.
    private static let special: [UInt16: (name: String, key: UInt32)] = {
        var all: [UInt16: (String, UInt32)] = [
            36: ("enter", CBP_KEY_ENTER), 76: ("numpad_enter", CBP_KEY_ENTER), 48: ("tab", CBP_KEY_TAB), 51: ("backspace", CBP_KEY_BACKSPACE),
            53: ("escape", CBP_KEY_ESCAPE), 114: ("insert", CBP_KEY_INSERT), 117: ("delete", CBP_KEY_DELETE),
            123: ("arrow_left", CBP_KEY_LEFT), 124: ("arrow_right", CBP_KEY_RIGHT), 125: ("arrow_down", CBP_KEY_DOWN), 126: ("arrow_up", CBP_KEY_UP),
            115: ("home", CBP_KEY_HOME), 119: ("end", CBP_KEY_END), 116: ("page_up", CBP_KEY_PAGE_UP), 121: ("page_down", CBP_KEY_PAGE_DOWN),
        ]
        let f: [UInt16] = [122, 120, 99, 118, 96, 97, 98, 100, 101, 109, 103, 111, 105, 107, 113, 106, 64, 79, 80, 90]
        for (i, code) in f.enumerated() { all[code] = ("f\(i + 1)", CBP_KEY_F + UInt32(i) + 1) }
        return all.mapValues { ($0.0, CBP_KEYS + $0.1) }
    }()

    static func name(of event: NSEvent) -> String? { special[event.keyCode]?.name }

    /// The key alone, whatever is held with it. Nil for one that means nothing to a terminal.
    static func key(of event: NSEvent) -> UInt32? {
        if let k = special[event.keyCode] { return k.key }
        guard let c = event.characters(byApplyingModifiers: [])?.unicodeScalars.first?.value, c >= 0x20, c != 0x7f, !isPrivate(c) else { return nil }
        return c
    }

    static func mods(_ flags: NSEvent.ModifierFlags) -> UInt32 {
        var m: UInt32 = 0
        if flags.contains(.shift) { m |= CBP_SHIFT }
        if flags.contains(.control) { m |= CBP_CONTROL }
        if flags.contains(.option) { m |= CBP_OPTION }
        if flags.contains(.command) { m |= CBP_COMMAND }
        if flags.contains(.capsLock) { m |= CBP_CAPS_LOCK }
        if isRightOption(flags) { m |= CBP_RIGHT_OPTION }
        return m
    }

    /// Whether Option is Alt here, and so has no part in which character a key gives.
    static func optionIsAlt(_ flags: NSEvent.ModifierFlags, _ which: TerminalConfig.OptionIsAlt) -> Bool {
        guard flags.contains(.option) else { return false }
        return switch which {
        case .neither: false
        case .both: true
        case .left: !isRightOption(flags)
        case .right: isRightOption(flags)
        }
    }

    /// Only text goes along with a key: AppKit has characters of its own for arrows and the like,
    /// and control codes are the library's to make.
    static func text(_ s: String) -> String {
        guard let c = s.unicodeScalars.first?.value else { return "" }
        return c < 0x20 || c == 0x7f || isPrivate(c) ? "" : s
    }

    private static func isPrivate(_ c: UInt32) -> Bool { (0xf700...0xf8ff).contains(c) }
    private static func isRightOption(_ flags: NSEvent.ModifierFlags) -> Bool {
        flags.contains(.option) && flags.rawValue & UInt(NX_DEVICERALTKEYMASK) != 0 && flags.rawValue & UInt(NX_DEVICELALTKEYMASK) == 0
    }
}
