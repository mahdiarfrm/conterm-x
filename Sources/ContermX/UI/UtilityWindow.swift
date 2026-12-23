import AppKit

/// A window that holds no terminal: About. The app's key monitor hands it the
/// keyboard, so ⌘W and the other pane shortcuts never reach a terminal behind
/// it, and it never counts among `AppDelegate.windows`.
final class UtilityWindow: NSWindow {
    /// `nil` swallows the event; returning it leaves it to the window and
    /// the menus.
    func route(_ event: NSEvent) -> NSEvent? {
        switch TextEditingKeys.route(event, in: self) {
        case .done:       return nil
        case .deliver:    return event
        case .notForText: break
        }
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if event.keyCode == 53 && mods.isEmpty
            || mods == .command && event.charactersIgnoringModifiers?.lowercased() == "w" {
            performClose(nil)
            return nil
        }
        return event
    }

    static func closeAll() {
        for window in NSApp.windows.compactMap({ $0 as? UtilityWindow }) { window.close() }
    }
}

/// The keys of a text field outside the terminal. The Edit menu carries no
/// key equivalents, which would shadow the terminal's, so they are served
/// from the key monitor.
@MainActor
enum TextEditingKeys {
    enum Outcome { case notForText, done, deliver }

    static func route(_ event: NSEvent, in window: NSWindow?) -> Outcome {
        guard let text = window?.firstResponder as? NSText else { return .notForText }
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        // An input method's own Esc.
        if event.keyCode == 53, (text as? NSTextView)?.hasMarkedText() == true { return .deliver }
        guard mods == .command || mods == [.command, .shift] else { return .notForText }
        let action: Selector? = switch (event.charactersIgnoringModifiers?.lowercased(), mods == .command) {
        case ("a", true): #selector(NSText.selectAll(_:))
        case ("c", true): #selector(NSText.copy(_:))
        case ("v", true): #selector(NSText.paste(_:))
        case ("x", true): #selector(NSText.cut(_:))
        case ("z", let undo): Selector((undo ? "undo:" : "redo:"))
        default: nil
        }
        guard let action else { return .notForText }
        return NSApp.sendAction(action, to: nil, from: window) ? .done : .deliver
    }
}
