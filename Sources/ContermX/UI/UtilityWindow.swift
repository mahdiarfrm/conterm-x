import AppKit

/// A window that holds no terminal: Settings, About. The app's key monitor
/// hands it the keyboard, so ⌘W and the other pane shortcuts never reach a
/// terminal behind it, and it never counts among `AppDelegate.windows`.
final class UtilityWindow: NSWindow {
    /// Something for Esc to undo before it closes the window; true if it did.
    var onEscape: (() -> Bool)?

    /// `nil` swallows the event; returning it leaves it to the window and
    /// the menus.
    func route(_ event: NSEvent) -> NSEvent? {
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let text = firstResponder as? NSText
        if event.keyCode == 53, mods.isEmpty {
            // An input method's own Esc, and a sheet's, come first.
            if (text as? NSTextView)?.hasMarkedText() == true || attachedSheet != nil { return event }
            if onEscape?() != true { performClose(nil) }
            return nil
        }
        guard mods == .command || mods == [.command, .shift] else { return event }
        // The Edit menu carries no key equivalents (they would shadow the
        // terminal's), so text fields are served here.
        let action: Selector? = switch (event.charactersIgnoringModifiers?.lowercased(), mods == .command) {
        case ("w", true): #selector(performClose(_:))
        case ("a", true) where text != nil: #selector(NSText.selectAll(_:))
        case ("c", true) where text != nil: #selector(NSText.copy(_:))
        case ("v", true) where text != nil: #selector(NSText.paste(_:))
        case ("x", true) where text != nil: #selector(NSText.cut(_:))
        case ("z", let undo) where text != nil: Selector((undo ? "undo:" : "redo:"))
        default: nil
        }
        guard let action else { return event }
        return NSApp.sendAction(action, to: nil, from: self) ? nil : event
    }

    static func closeAll() {
        for window in NSApp.windows.compactMap({ $0 as? UtilityWindow }) { window.close() }
    }
}
