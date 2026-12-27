import AppKit
import CxCore

/// CONTERM_OPEN_ON_LAUNCH opens one surface shortly after launch and
/// leaves it open, so its cost at rest can be measured — and the
/// surface captured — from outside without driving the UI. A value
/// is a surface name, optionally `name:argument`:
///   settings[:page]  about  briefing  agents  activity  permissions  auto-connect
///   history  review  sessions  palette[:<mode>]  search  notifications
///   session-panel[:<page>]  plugin:<address>[ <folder>]  plugin:accept
///   plugin:remove  rename-tab  rename-session  edit-group  alert  dismiss
///   welcome, and on it a choice: welcome:light  match  ghostty  solid  15
///   agents, or connecting and connected for that page's scene
///   pill  copied  pasted, of the active pane
///   type:<text>  layout:<tabs>  light  dark  at:<seconds>
///   switcher, and in it focus:<n>
///   tabs[:<n>, picking one, or :far, the largest elsewhere], menu-bar[:open], also in the background
/// or a session step: window  tab  split  block[:<type>]  session[:<id>]  label:<name>  detach
///   new-on:<host>  connect:<host>  pick-host
///   close-window  close-pane  undo-close  zoom  quick  quit  drop:<file>
/// or, also without a window: quit-completely, reopen as the Dock asks for it,
///   log-out as macOS asks for it, stay:off,
///   remember:off, menus, which logs what the Dock and the menu
///   bar offer, and pick:<title> of those
/// or a look for updates, with a feed in CONTERM_UPDATE_FEED:  update
/// or a key press in the key window, ⇧⌘ first if held: key:⌘w  key:esc
/// or as init.lua writes it: key:ctrl+a  key:n
/// or press:<title>, the first button of the window that is called that, and
/// fill:<text>, its first text field
/// Several, separated by commas, run 1.5 s apart.
/// CONTERM_OPEN_DELAY overrides the wait (seconds, default 6), and
/// CONTERM_BACKGROUND keeps the app from taking the keyboard.
@MainActor
struct InspectionScript {
    let app: AppDelegate

    func start() {
        let env = ProcessInfo.processInfo.environment
        guard let request = env["CONTERM_OPEN_ON_LAUNCH"] else { return }
        // Each a step after the last; `at:<seconds>` sets the time of the next
        // instead, for a recording.
        var at = env["CONTERM_OPEN_DELAY"].flatMap(Double.init) ?? 6
        for step in request.split(separator: ",") {
            let parts = step.split(separator: ":", maxSplits: 1).map(String.init)
            let arg = parts.count > 1 ? parts[1] : nil
            if parts[0] == "at", let t = arg.flatMap(Double.init) { at = t; continue }
            DispatchQueue.main.asyncAfter(deadline: .now() + at) { self.step(parts[0].lowercased(), arg) }
            at += 1.5
        }
    }

    private static func paletteMode(_ name: String) -> AppState.PaletteMode? {
        switch name {
        case "agents":    .agents
        case "commands":  .actions
        case "sessions":  .sessions
        case "history":   .shellHistory
        case "ssh":       .sshHosts
        case "clipboard": .clipboard
        case "groups":    .groups
        case "favorites": .favorites
        case "run-all":   .runAll
        default:          nil
        }
    }

    private func step(_ name: String, _ arg: String?) {
        switch name {
        case "quit":      return NSApp.terminate(nil)
        case "stay":      return app.prefs.staysInBackground = arg != "off"
        case "remember":  return app.prefs.rememberWindowState = arg != "off"
        case "quit-completely": return app.quitCompletely(nil)
        case "reopen":    return sendSelf(AEEventID(kAEReopenApplication))
        case "log-out":   return sendSelf(AEEventID(kAEQuitApplication), reason: OSType(kAEReallyLogOut))
        case "quick":     return QuickTerminal.shared.toggle()
        case "menu-bar":  return MenuBarItem.shared.inspect(open: arg == "open")
        case "menus":     return menus.forEach { m in
            NSLog("%@", "inspection: \(m.items.map { $0.isSeparatorItem ? "|" : Self.text($0) })")
        }
        case "pick":
            guard let m = menus.first(where: { $0.items.contains { $0.title == arg } }) else { return NSLog("inspection: no item %@", arg ?? "") }
            return m.performActionForItem(at: m.indexOfItem(withTitle: arg!))
        default: break
        }
        guard let wc = app.windows.last else { return }
        let state = wc.state
        switch name {
        case "settings":  SettingsModel.shared.show(arg.flatMap(SettingsPage.init))
        case "about":     AboutPanel.shared.show()
        case "permissions": PermissionsPanel.shared.show()
        case "auto-connect": AutoConnect.shared.set(arg != "off")
        case "tailscale": arg == "sign-out" ? TailnetModel.shared.asksSignOut = true : TailnetModel.shared.startSignIn()
        case "tabs":
            if let n = arg.flatMap(Int.init), state.tabs.indices.contains(n - 1) {
                state.tabOverview.pick(state.tabs[n - 1].id, state)
            } else if arg == "far" { state.tabOverview.pickFar(state) } else { state.tabOverview.open(state) }
        case "pill":      state.selectedTab?.paneTree.activePane?.pillPinned.toggle()
        case "copied", "pasted":
            state.selectedTab?.paneTree.activePane?.clip = Pane.Clip(pasted: name == "pasted", text: arg ?? "text")
        case "briefing":  state.openBriefing()
        case "palette":
            state.paletteOpen = true
            state.paletteMode = arg.flatMap(Self.paletteMode) ?? .commands
        case "agents":    state.openAgentCenter(tab: .live)
        case "activity":  state.openAgentCenter(tab: .activity)
        case "history":   state.openAgentToolsForActivePane()
        case "plugin":
            // plugin:<address>[ <folder>], plugin:accept, plugin:remove
            SettingsModel.shared.show(.plugins)
            let words = (arg ?? "").split(separator: " ").map(String.init), plugins = PluginsModel.shared
            switch words.first {
            case "accept": plugins.accept()
            case "remove": plugins.installed.first.map(plugins.remove)
            case let address?: plugins.look(at: address, path: words.dropFirst().first)
            case nil: break
            }
        case "session-panel": state.openSessionPanel(arg.flatMap(SessionPage.init) ?? .timeline)
        case "review":    state.openWorktreeReviewForActivePane()
        case "sessions":
            state.paletteOpen = true
            state.paletteMode = .sessions
        case "rename-session": state.beginRenameSession()
        case "rename-tab": state.selectedTab.map(state.beginRename)
        case "edit-group": state.beginRenameGroup(app.tabGroups.create().id)
        case "search":    state.openSearch(prefill: arg)
        case "notifications": state.notificationsOpen = true
        case "alert":
            state.ask(DropAlert(topic: "Sessions", title: "End “build”?",
                                message: "2 shells. Anything running in it stops.",
                                tone: .bad, buttons: ["End Session", "Cancel"])) { _ in }
        case "dismiss":
            state.paletteOpen = false
            state.searchOpen = false
            state.notificationsOpen = false
            state.agentCenterOpen = false
            state.agentTools = nil
            state.worktreeReview = nil
            state.sessionPanel = nil
            state.renameTarget = nil
            state.renameSession = nil
            state.renameGroupID = nil
            if state.briefingOpen { state.closeBriefing() }
            state.answerDropAlert()
        case "window":    app.openNewWindow()
        case "group":
            if let tab = state.selectedTab {
                let g = app.tabGroups.create()
                app.tabGroups.assign(tab, to: g.id)
            }
        case "tab":       state.addTab()
        case "split":     state.splitSelected(direction: .horizontal)
        case "block":     state.openBlock(arg ?? "files")
        case "split-down": state.splitSelected(direction: .vertical)
        case "session":
            DetachedSessions.shared.refresh()
            let rows = DetachedSessions.shared.rows
            if let s = arg == nil ? rows.first : rows.first(where: { $0.id == arg }) { app.openSession(s, instead: state) }
        case "new-on":    arg.map { app.openNewSession(on: $0) }
        case "connect":   app.connect(to: arg, instead: state)
        case "pick-host":
            state.paletteOpen = true
            state.paletteMode = .sshHosts
        case "label":     app.sessions.label(state.sessionID.uuidString, arg)
        case "detach":
            state.closeOutcome = .detach
            wc.window.close()
        case "close-window": wc.window.performClose(nil)
        case "close-pane": state.closeActivePaneOrTab()
        case "zoom":      state.toggleZoom()
        case "drop":      _ = arg.map { state.selectedTab?.paneTree.activePane?.controller?.onFileDrop?([$0]) }
        case "undo-close": state.reopenClosed()
        case "key":       arg.map(press)
        case "press":     arg.map { pressButton($0, in: wc.window) }
        case "fill":      arg.map { fillField(with: $0, in: wc.window) }
        case "type":
            // A letter at a time, as a hand would.
            for (i, c) in (arg ?? "").enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.09) { [weak window = wc.window] in
                    (window?.firstResponder as? NSTextView)?.insertText(String(c), replacementRange: NSRange(location: NSNotFound, length: 0))
                }
            }
        case "switcher":  state.switcher.toggle(state)
        case "focus":     arg.flatMap(Int.init).map { n in if state.switcher.order.indices.contains(n - 1) { state.switcher.focus = state.switcher.order[n - 1] } }
        case "layouts":   state.layoutsOpen.toggle()
        case "layout":    arg.flatMap(Preferences.TabOrientation.init).map { app.prefs.tabOrientation = $0 }
        case "welcome":
            guard let flow = state.welcomeFlow else { return state.setupWizardVisible = true }
            let looks: [String: WelcomeFlow.Look] = ["dark": .dark, "light": .light, "match": .matchMac,
                                                     "ghostty": .use(.ghostty), "conterm": .use(.conterm)]
            if let look = arg.flatMap({ looks[$0] }) { flow.choices.look = look }
            if let size = arg.flatMap(Double.init) { flow.choices.fontSize = size }
            if arg == "agents" { flow.choices.agents.toggle() }
            if arg == "solid" { flow.choices.isBlurred.toggle() }
            if let p = arg.flatMap(WelcomeFlow.Pretence.init) { flow.pretence = p }
        case "light", "dark": app.prefs.lightGlass = name == "light"
        case "end-all":   app.quitAndEndAll(nil)
        case "update":    UpdateChecker.shared.check()
        default: break
        }
    }

    /// The Dock icon's, the menu bar's and the app's own.
    private var menus: [NSMenu] {
        let bar = NSMenu()
        MenuBarItem.shared.menuNeedsUpdate(bar)
        return [app.applicationDockMenu(NSApp), bar, NSApp.mainMenu?.items.first?.submenu].compactMap { $0 }
    }

    private static func text(_ item: NSMenuItem) -> String {
        guard #available(macOS 14.4, *), let more = item.subtitle else { return item.title }
        return "\(item.title) (\(more))"
    }

    /// The event macOS or the Dock would send.
    private func sendSelf(_ id: AEEventID, reason: OSType? = nil) {
        let event = NSAppleEventDescriptor(eventClass: AEEventClass(kCoreEventClass), eventID: id,
                                           targetDescriptor: .init(processIdentifier: getpid()),
                                           returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
        reason.map { event.setAttribute(.init(enumCode: $0), forKeyword: AEKeyword(kAEQuitReason)) }
        do { try event.sendEvent(options: [.noReply], timeout: 5) } catch { NSLog("inspection: %@", "\(error)") }
    }

    /// Synthesised, so that it needs neither the pointer nor the front.
    private func pressButton(_ title: String, in window: NSWindow) {
        // SwiftUI makes its elements only once somebody asks for them this way.
        NSApp.accessibilitySetValue(true, forAttribute: .init(rawValue: "AXEnhancedUserInterface"))
        var next: [NSObject] = window.contentView.map { [$0] } ?? []
        while !next.isEmpty {
            let e = next.removeFirst()
            guard let a = e as? NSAccessibilityElementProtocol & NSObject else { continue }
            let names = ["accessibilityLabel", "accessibilityTitle"].map { a.responds(to: Selector(($0))) ? a.value(forKey: $0) as? String : nil }
            if names.contains(title) {
                let frame = a.accessibilityFrame(), at = window.convertPoint(fromScreen: .init(x: frame.midX, y: frame.midY))
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    NSEvent.mouseEvent(with: type, location: at, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                       windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
                        .map(window.sendEvent)
                }
                return
            }
            next += (a.responds(to: Selector(("accessibilityChildren"))) ? a.value(forKey: "accessibilityChildren") as? [NSObject] : nil) ?? []
        }
        NSLog("inspection: no button called %@", title)
    }

    private func fillField(with text: String, in window: NSWindow) {
        var next: [NSView] = window.contentView.map { [$0] } ?? []
        while !next.isEmpty {
            let v = next.removeFirst()
            if let field = v as? NSTextField, field.isEditable {
                window.makeFirstResponder(field)
                field.currentEditor()?.insertText(text)
                return
            }
            next += v.subviews
        }
        NSLog("inspection: no field to fill")
    }

    /// Queued like a real press, so it meets the key monitor and the menus.
    private func press(_ key: String) {
        if key.contains("+") || key.count == 1, let c = try? KeyChord(parsing: key) { return press(c) }
        guard let window = NSApp.keyWindow ?? (AppDelegate.inBackground ? app.windows.last?.window : nil) else {
            return clog("conterm: no key window for \(key)")
        }
        let named: [String: (String, UInt16)] = ["esc": ("\u{1b}", 53), "return": ("\r", 36), "left": ("\u{F702}", 123),
                                                 "right": ("\u{F703}", 124), "down": ("\u{F701}", 125), "up": ("\u{F700}", 126), "delete": ("\u{7f}", 51)]
        let bare = String(key.drop { "⇧⌘⌥".contains($0) })
        let (character, code) = named[bare] ?? (bare, 0)
        var held: NSEvent.ModifierFlags = key.contains("⌘") ? .command : []
        if key.contains("⇧") { held.insert(.shift) }
        if key.contains("⌥") { held.insert(.option) }
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            guard let event = NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: held,
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, characters: character, charactersIgnoringModifiers: character,
                isARepeat: false, keyCode: code) else { return }
            NSApp.postEvent(event, atStart: false)
        }
    }

    /// One with modifiers; letters only, by where they are on a US keyboard.
    private func press(_ c: KeyChord) {
        let codes: [String: UInt16] = ["a": 0, "s": 1, "d": 2, "h": 4, "g": 5, "x": 7, "y": 16, "r": 15, "n": 45, "l": 37]
        guard let window = NSApp.keyWindow ?? (AppDelegate.inBackground ? app.windows.last?.window : nil), let code = codes[c.key] else { return }
        var flags: NSEvent.ModifierFlags = []
        if c.modifiers.contains(.cmd) { flags.insert(.command) }
        if c.modifiers.contains(.ctrl) { flags.insert(.control) }
        if c.modifiers.contains(.shift) { flags.insert(.shift) }
        guard let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber, context: nil, characters: c.key, charactersIgnoringModifiers: c.key,
            isARepeat: false, keyCode: code) else { return }
        NSApp.postEvent(event, atStart: false)
    }
}
