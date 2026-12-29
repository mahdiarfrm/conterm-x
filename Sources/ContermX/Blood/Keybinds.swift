import AppKit

/// The `keybind` lines: which keys do something in the terminal instead of going to its program.
/// The app's own shortcuts come before these, in KeyRouter and the menus.
struct Keybinds {
    struct Trigger: Hashable {
        var mods: UInt = 0
        /// Of the key without modifiers: its character, or its name.
        var key: String
    }
    private(set) var actions: [Trigger: String] = [:]

    mutating func take(_ line: String) {
        if line.isEmpty || line == "clear" { return actions = [:] }
        // The key itself may be `=`, as in `super+==increase_font_size:1`.
        guard let eq = line.dropFirst().firstIndex(of: "=") else { return }
        var from = eq
        if line[..<eq].hasSuffix("+"), line.index(after: eq) < line.endIndex, line[line.index(after: eq)] == "=" { from = line.index(after: eq) }
        let action = String(line[line.index(after: from)...])
        guard let t = Self.trigger(line[..<from]) else { return }
        actions[t] = action == "unbind" ? nil : action
    }

    /// Nil for a sequence of keys, and for a key that isn't one here.
    static func trigger(_ s: Substring) -> Trigger? {
        var s = s.trimmingCharacters(in: .whitespaces)
        for prefix in ["global:", "all:", "unconsumed:", "performable:"] where s.hasPrefix(prefix) { s.removeFirst(prefix.count) }
        guard !s.isEmpty, s == ">" || !s.contains(">") else { return nil }
        var t = Trigger(key: ""), parts = s.components(separatedBy: "+")
        if s.hasSuffix("+") { parts = Array(parts.dropLast(2)) + ["+"] }
        for part in parts {
            switch part.lowercased() {
            case "shift": t.mods |= NSEvent.ModifierFlags.shift.rawValue
            case "ctrl", "control": t.mods |= NSEvent.ModifierFlags.control.rawValue
            case "alt", "opt", "option": t.mods |= NSEvent.ModifierFlags.option.rawValue
            case "super", "cmd", "command": t.mods |= NSEvent.ModifierFlags.command.rawValue
            case let key where t.key.isEmpty: t.key = named[key] ?? key
            default: return nil
            }
        }
        return t.key.isEmpty ? nil : t
    }

    func action(for event: NSEvent) -> String? {
        guard event.type == .keyDown, !actions.isEmpty else { return nil }
        let mods = event.modifierFlags.intersection([.shift, .control, .option, .command]).rawValue
        let names = [PaneKeys.name(of: event), event.characters(byApplyingModifiers: [])?.lowercased()].compactMap { $0 }
        for n in names { if let a = actions[.init(mods: mods, key: n)] { return a } }
        // `super++` is the character that Shift gives, without naming Shift.
        guard mods & NSEvent.ModifierFlags.shift.rawValue != 0, let shifted = event.characters(byApplyingModifiers: .shift) else { return nil }
        return actions[.init(mods: mods & ~NSEvent.ModifierFlags.shift.rawValue, key: shifted)]
    }

    private static let named = [
        "bracket_left": "[", "bracket_right": "]", "backslash": "\\", "space": " ", "comma": ",", "period": ".", "slash": "/",
        "semicolon": ";", "quote": "'", "backquote": "`", "minus": "-", "equal": "=", "plus": "+", "return": "enter", "esc": "escape",
        "left": "arrow_left", "right": "arrow_right", "up": "arrow_up", "down": "arrow_down",
        "digit_0": "0", "digit_1": "1", "digit_2": "2", "digit_3": "3", "digit_4": "4",
        "digit_5": "5", "digit_6": "6", "digit_7": "7", "digit_8": "8", "digit_9": "9",
    ]
}
