import AppKit
import SwiftUI

/// Decides who gets a key before a terminal does. Whatever is in front is asked
/// first, from a question that has to be answered down to the app's own
/// shortcuts; a key that nobody takes goes on to the terminal.
@MainActor
final class KeyRouter {
    private enum Answer {
        /// It was used, and nobody else gets it.
        case taken
        /// It goes to whatever has the keyboard, past all that would follow.
        case passed
        case next
    }
    private typealias Step = (NSEvent, AppState) -> Answer

    private unowned let app: AppDelegate
    private var monitor: Any?
    init(_ app: AppDelegate) { self.app = app }

    func install() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] e in
            guard let self else { return e }
            return self.route(e)
        }
    }

    /// Nil when it was taken.
    private func route(_ event: NSEvent) -> NSEvent? {
        if QuickTerminal.shared.recording { QuickTerminal.shared.record(event); return nil }
        if let utility = NSApp.keyWindow as? UtilityWindow { return utility.route(event) }
        if let quick = NSApp.keyWindow as? QuickPanel { return quick.route(event) }
        // There is none while the last window closes.
        guard let state = app.state else { return event }
        if !event.isARepeat { pressed = event.timestamp }
        let steps: [Step] = [arrival, question, crossing, welcome, settings, overview, userKeys, escape, calls, palette, timeline, editing, page, prompts, numbers, chords, commands, block]
        for step in steps {
            switch step(event, state) {
            case .taken: return nil
            case .passed: return event
            case .next: continue
            }
        }
        return event
    }

    // MARK: What is in front

    /// When the key went down that is held now.
    private var pressed: TimeInterval = 0

    private func arrival(_ event: NSEvent, _ state: AppState) -> Answer {
        guard let since = state.arrived else { return .next }
        if Self.isForLast(at: event.timestamp, pressed: pressed, arrived: since, isBehind: state.stand == .behind, command: event.modifierFlags.contains(.command)) { return .taken }
        if !event.isARepeat { state.arrived = nil }
        return .next
    }

    /// What is pressed while a session gives way to the one before was meant for
    /// the first. A held ⌃D would end the next one too, and so on.
    static func isForLast(at now: TimeInterval, pressed: TimeInterval, arrived: TimeInterval, isBehind: Bool, command: Bool) -> Bool {
        if pressed < arrived { return true }
        return !command && (isBehind || now < arrived + 0.5)
    }

    private func crossing(_ event: NSEvent, _ state: AppState) -> Answer {
        let key = event.modifierFlags.contains(.command) ? event.key : nil
        switch Self.onTheWay(isUnderWay: state.crossing.way != nil, isArriving: state.isArriving, isEscape: event.keyCode == 53, command: key) {
        case .none: return .next
        case .pass: return .passed
        case .take: return .taken
        case .cancel: state.crossing.cancel(state); return .taken
        }
    }

    /// Pressed with ⌘, these are the app's and the system's whatever is shown.
    private static let systems: Set = ["q", "h", "m", "n", "`", ","]

    enum OnTheWay { case none, pass, take, cancel }

    /// While the picture of another session fills the window, a key must not
    /// reach the one that is hidden under it: ⌘W would close a pane there that
    /// nobody sees. `command`: the letter pressed with ⌘.
    static func onTheWay(isUnderWay: Bool, isArriving: Bool, isEscape: Bool, command: String?) -> OnTheWay {
        // The window is the new session's by now. Esc and ⌘W are still meant for the picture.
        if isArriving { return isEscape || command == "w" ? .take : .none }
        guard isUnderWay else { return .none }
        if isEscape || command == "w" { return .cancel }
        return command.map(systems.contains) == true ? .pass : .take
    }

    /// An alert in a window owns the keyboard while it is up: Esc cancels, Return
    /// confirms, Tab goes through the buttons, Space presses the one it is on,
    /// and only chords with ⌘ pass.
    private func question(_ event: NSEvent, _: AppState) -> Answer {
        let isEscape = event.keyCode == 53, isReturn = event.keyCode == 36 || event.keyCode == 76
        if let asking = app.allWindows.first(where: { $0.state.dropAlert != nil })?.state, let alert = asking.dropAlert {
            if isEscape { asking.answerDropAlert(); return .taken }
            if isReturn { if alert.returnAnswers { asking.answerDropAlert(0) }; return .taken }
            if !event.modifierFlags.contains(.command) {
                switch event.keyCode {
                case 48: asking.dropAlertFocus = alert.button(after: asking.dropAlertFocus, back: event.modifierFlags.contains(.shift))
                // Not a held one, which was meant for what the question covered.
                case 49 where !event.isARepeat: asking.dropAlertFocus.map(asking.answerDropAlert)
                default: break
                }
                return .taken
            }
        }
        return .next
    }

    /// The welcome owns the keyboard while it's up: Return moves on, Esc and ⌘[
    /// go back, the arrows do both, ⌘Q still quits, Tab and Space work its
    /// controls, and nothing reaches the terminal behind it. A question it asks
    /// is a sheet with keys of its own.
    private func welcome(_ event: NSEvent, _ state: AppState) -> Answer {
        guard let flow = state.welcomeFlow, NSApp.keyWindow == nil || NSApp.keyWindow === state.ownWindow else { return .next }
        switch (event.keyCode, event.modifierFlags.intersection([.command, .option, .control, .shift])) {
        // Not a held Return, which would run through every page.
        case (36, []), (76, []): if !event.isARepeat { flow.next() }
        case (53, []), (33, [.command]), (123, _): flow.back()
        case (124, _): if !flow.isLast { flow.next() }
        case (12, [.command]): return .passed   // ⌘Q
        case (48, []), (48, [.shift]), (49, []):
            if !(NSApp.keyWindow?.firstResponder is Ghostty.SurfaceView) { return .passed }
        default: break
        }
        return .taken
    }

    /// Settings has text fields, and is in front of what the rest of the
    /// shortcuts act on.
    private func settings(_ event: NSEvent, _ state: AppState) -> Answer {
        guard state.settingsOpen, !state.paletteOpen else { return .next }
        if event.keyCode == 53 { SettingsModel.shared.escape(); return .taken }
        switch TextEditingKeys.route(event, in: NSApp.keyWindow) {
        case .done: return .taken
        case .deliver: return .passed
        case .notForText: break
        }
        guard event.modifierFlags.contains(.command) else { return .passed }
        switch event.key {
        case "w", ",": state.settingsOpen = false; return .taken
        // The palette is the way to everything else, so also out of here.
        case "k": state.settingsOpen = false; return .next
        case "q", "h", "m": return .passed
        default: return .taken
        }
    }

    private func overview(_ event: NSEvent, _ state: AppState) -> Answer {
        if state.naming.isOn, state.dropAlert == nil { return state.naming.key(event) ? .taken : .passed }
        if state.switcher.isOpen, state.dropAlert == nil, !state.paletteOpen { return state.switcher.key(event, state) ? .taken : .passed }
        return state.tabOverview.isOpen && !state.paletteOpen && state.dropAlert == nil
            && state.tabOverview.key(event, state) ? .taken : .next
    }

    /// The keys of init.lua, where the terminal has the keyboard.
    private func userKeys(_ event: NSEvent, _ state: AppState) -> Answer {
        !state.paletteOpen && !state.searchOpen && !state.agentCenterOpen && state.agentTools == nil && state.sessionPanel == nil
            && LuaActions.shared.press(event, typing: NSApp.keyWindow?.firstResponder is NSText) ? .taken : .next
    }

    /// The record of an agent's calls has no field that would have the keyboard.
    private func calls(_ event: NSEvent, _ state: AppState) -> Answer {
        guard let shown = state.agentTools, !state.paletteOpen, state.dropAlert == nil,
              event.modifierFlags.intersection([.command, .option, .control, .shift]).isEmpty,
              let pane = state.pane(id: shown.paneID) else { return .next }
        return state.toolBrowser.key(event.keyCode, in: pane.toolRuns) ? .taken : .next
    }

    /// Closes what is open, one thing at a time.
    private func escape(_ event: NSEvent, _ state: AppState) -> Answer {
        guard event.keyCode == 53 else { return .next }
        // The palette goes back a level before it closes.
        if state.paletteOpen { state.palette.escapes &+= 1 }
        else if state.searchOpen { state.toggleSearch() }
        else if state.sessionPanel != nil { state.closeSessionPanel() }
        else if state.agentTools != nil { state.closeAgentTools() }
        else if state.agentCenterOpen { state.toggleAgentCenter() }
        else if state.briefingOpen { state.closeBriefing() }
        else if state.notificationsOpen { state.notificationsOpen = false }
        else if state.tailnetOpen { state.tailnetOpen = false }
        else { return .passed }
        return .taken
    }

    /// Its text field has the keyboard and would keep the arrows and Return to
    /// itself, so that `.onMoveCommand` around it never fires.
    private func palette(_ event: NSEvent, _ state: AppState) -> Answer {
        guard state.paletteOpen else {
            // The terminal beside the search field can have the keyboard too, and Tab is its own then.
            return state.searchOpen && state.ownWindow?.firstResponder is NSText && state.searchStops.key(event) ? .taken : .next
        }
        // The tab groups have fields of their own, and Tab goes from one to the next.
        if state.paletteMode != .groups, state.palette.stops.key(event) { return .taken }
        if event.has([.command]) {
            // ⌘⌫ deletes the focused favorite.
            if event.keyCode == 51 { state.palette.deletes &+= 1; return .taken }
            if let n = Int(event.charactersIgnoringModifiers ?? ""), AppState.paletteCategories.indices.contains(n - 1) {
                state.pickPaletteCategory(n - 1)
                return .taken
            }
        }
        switch event.keyCode {
        case 126: state.palette.step(-1)
        case 125: state.palette.step(1)
        case 123, 124:
            guard !event.has([.command]), state.palette.stepAcross(event.keyCode == 123 ? -1 : 1) else { return .next }
        case 36:
            state.palette.withOption = event.has([.option])
            state.palette.returns &+= 1
        default: return .next
        }
        return .taken
    }

    /// ↑ and ↓ go through what happened, and Return branches from there.
    private func timeline(_ event: NSEvent, _ state: AppState) -> Answer {
        guard state.sessionPanel != nil, !state.paletteOpen, !state.moments.order.isEmpty,
              event.modifierFlags.isDisjoint(with: [.command, .option, .control, .shift]) else { return .next }
        switch event.keyCode {
        case 125: state.moments.move(back: false)
        case 126: state.moments.move(back: true)
        case 36 where !event.isARepeat, 76 where !event.isARepeat: state.moments.press()
        default: return .next
        }
        return .taken
    }

    // MARK: Shortcuts

    /// The Edit menu has no keys, so that it never takes ⌘C and ⌘V from the
    /// terminal. Text fields get theirs here; a terminal is no `NSText`.
    private func editing(_ event: NSEvent, _: AppState) -> Answer {
        guard event.has([.command]) || event.has([.command, .shift]), NSApp.keyWindow?.firstResponder is NSText else { return .next }
        let action: Selector? = switch event.key {
        case "a": #selector(NSText.selectAll(_:))
        case "c": #selector(NSText.copy(_:))
        case "v": #selector(NSText.paste(_:))
        case "x": #selector(NSText.cut(_:))
        case "z": event.modifierFlags.contains(.shift) ? Selector(("redo:")) : Selector(("undo:"))
        default: nil
        }
        return action.map { NSApp.sendAction($0, to: nil, from: nil) } == true ? .taken : .next
    }

    /// Return on the page of a tab that is out goes to its window.
    private func page(_ event: NSEvent, _ state: AppState) -> Answer {
        guard event.keyCode == 36 || event.keyCode == 76, event.has([]), !state.isCovered,
              let tab = state.chosenTab, state.isAway(tab) else { return .next }
        state.reveal(tab)
        return .taken
    }

    /// ⌘↑ and ⌘↓ jump between the shell's prompts, by the marks it makes. In one
    /// that makes none the key is the terminal's.
    private func prompts(_ event: NSEvent, _ state: AppState) -> Answer {
        guard event.has([.command]), event.keyCode == 126 || event.keyCode == 125, !state.paletteOpen, !state.searchOpen,
              let terminal = state.selectedTab?.paneTree.activePane?.controller else { return .next }
        return terminal.performBindingAction("jump_to_prompt:\(event.keyCode == 126 ? -1 : 1)") ? .taken : .next
    }

    /// ⌘1 to ⌘9 go to a tab, ⌥1 to ⌥9 to a pane in it, by the number in its bar.
    private func numbers(_ event: NSEvent, _ state: AppState) -> Answer {
        // Without modifiers: ⌥ makes another character of the digit.
        guard event.key.count == 1, let n = Int(event.key), (1...9).contains(n) else { return .next }
        if event.has([.command]) { state.selectTab(index: n) }
        else if event.has([.option]) { state.selectPaneByIndex(n) }
        else { return .next }
        return .taken
    }

    /// Those with more than ⌘.
    ///
    /// ⌘↩ and ⌥↩ aren't here on purpose. `SurfaceView.keyDown` keeps them from
    /// the terminal but lets them go on through AppKit, for the shortcuts of
    /// apps that arrange windows.
    private func chords(_ event: NSEvent, _ state: AppState) -> Answer {
        let flags = event.modifierFlags
        if flags.contains([.command, .shift]) {
            switch event.key {
            case "d": state.splitSelected(direction: .vertical); return .taken
            case "a": state.toggleAgentCenter(); return dropKeyboard()
            default: break
            }
        }
        if event.has([.command, .shift]) {
            switch event.key {
            case "t": state.reopenClosed(); return .taken
            case "k": state.togglePalette(mode: .favorites); return dropKeyboard()
            case "i": state.togglePalette(mode: .runAll); return dropKeyboard()
            case "o": state.switcher.toggle(state); return .taken
            case "e": state.toggleBlock("files"); return .taken
            case "r": state.toggleBlock("review"); return .taken
            case "l": state.toggleBlock("todo"); return .taken
            case "u": state.toggleBlock("checks"); return .taken
            case "b": state.toggleBlock("browser"); return .taken
            default: break
            }
            if event.keyCode == 36 || event.keyCode == 76, state.toggleZoom() { return .taken }
        }
        if event.has([.command, .option]), event.key == "e" { state.toggleBlock("nvim"); return .taken }
        // Only while something is searched for; otherwise it is the terminal's.
        if event.key == "g", event.has([.command]) || event.has([.command, .shift]) {
            return state.navigateSearch(next: !flags.contains(.shift)) ? .taken : .next
        }
        return .next
    }

    private func commands(_ event: NSEvent, _ state: AppState) -> Answer {
        guard event.has([.command]) else { return .next }
        switch event.key {
        case "k": state.togglePalette(); return dropKeyboard()
        case "f": state.toggleSearch(); return dropKeyboard()
        case "t": state.newTab()
        case "w": state.closeActivePaneOrTab()
        case ",": SettingsModel.shared.show()
        case "d": state.splitSelected(direction: .horizontal)
        case "e":
            // The terminal takes its selection and answers with a search, which
            // opens the find bar. Without a selection the key goes on.
            guard state.selectedTab?.paneTree.activePane?.controller?.performBindingAction("search_selection") == true else { return .next }
            return dropKeyboard()
        default: return .next
        }
        return .taken
    }

    /// The keys that a block has for what can be done with it. After the app's
    /// own, and never one of the system's: it is somebody else's program.
    private func block(_ event: NSEvent, _ state: AppState) -> Answer {
        guard !event.modifierFlags.isDisjoint(with: [.command, .control]), !state.isCovered,
              !(event.has([.command]) && Self.systems.contains(event.key)),
              let block = state.selectedTab?.paneTree.activePane?.content as? BlockHost, block.hasKeys else { return .passed }
        return block.press(event) ? .taken : .passed
    }

    /// Takes the keyboard from the terminal, or the field that comes up couldn't
    /// have it and what is typed would go on into the shell.
    private func dropKeyboard() -> Answer {
        NSApp.keyWindow?.makeFirstResponder(nil)
        return .taken
    }
}

private extension NSEvent {
    /// With these modifiers and no other.
    func has(_ flags: NSEvent.ModifierFlags) -> Bool { modifierFlags.intersection([.command, .option, .control, .shift]) == flags }
    /// The letter of a shortcut. Under a layout of another script, such as
    /// Persian, that is the one the layout has for ⌘, as in every app's menus.
    var key: String {
        let typed = charactersIgnoringModifiers?.lowercased() ?? ""
        guard modifierFlags.contains(.command), let c = typed.unicodeScalars.first, !c.isASCII else { return typed }
        return characters(byApplyingModifiers: .command)?.lowercased() ?? typed
    }
}
