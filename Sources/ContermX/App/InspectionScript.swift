import AppKit
import CxCore

/// CONTERM_OPEN_ON_LAUNCH opens one surface shortly after launch and
/// leaves it open, so its cost at rest can be measured — and the
/// surface captured — from outside without driving the UI. A value
/// is a surface name, optionally `name:argument`:
///   settings[:<page, or the name of a setting>]  about  briefing  agents  permissions  auto-connect
///   history  review  sessions  palette[:<mode>]  search  notifications
///   transfers  tailnet
///   session-panel[:<page>]  plugin:<address>[ <folder>]  plugin:accept
///   plugin:remove  rename-tab  rename-session  edit-group  alert  dismiss
///   welcome, and on it a choice: welcome:light  match  ghostty  solid  15
///   agents, or connecting and connected for that page's scene
///   pill  copied  pasted, of the active pane
///   sound:<name>[ <place>], also in the background
///   restore:<file>, a backup to be asked about
///   type:<text>  layout:<tabs>  light  dark  front  at:<seconds>
///   switcher, and in it focus:<n>
///   tabs[:<n>, picking one, or :far, the largest elsewhere], menu-bar[:open], also in the background
/// or a session step: window  tab[:<type>]  split  block[:<type>]  path:<path>, as ⌘-clicked  editor  session[:<id>]  label:<name>  detach
///   new-on:<host>  connect:<host>  pick-host
///   close-window  close-pane  end-session  undo-close  zoom  quick  quit
///   drop:<file>|<file>…, which may be on another machine, as for `cx cp`
/// or, also without a window: quit-completely, reopen as the Dock asks for it,
///   log-out as macOS asks for it, stay:off,
///   remember:off, menus, which logs what the Dock and the menu
///   bar offer, and pick:<title> of those
/// or a tab's own window: tab-out[:<n>]  tab-back[:<n>]  tab-go[:<n>]  tab-close[:<n>]
///   select:<n>  tab-drop:<n>@<x>x<y>, as a drag that ends there on the screen
///   tab-report, a line in the log  in-tab:<step>, a step of these in the last such window
/// or a look for updates, with a feed in CONTERM_UPDATE_FEED:  update
/// or a key press in the key window, ⇧⌘ first if held: key:⌘w  key:esc
/// or as init.lua writes it: key:ctrl+a  key:n
/// or press:<title>, the first button of the window that is called that, and
/// fill:<text>, its first text field
/// or elements[:<words>], which logs what VoiceOver finds in the window, only
///   the elements with those words in them if given, and what has the keyboard
/// or wheel:<lines>, turned up over the middle of the window, the pointer at rest
/// or read[:<action of Ghostty's, done first>], which logs the terminal as
///   VoiceOver reads it, a line at a time
/// or scale:<n>, the interface's size
/// or contrast[:off], for this copy alone and whatever the system is set to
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
            DispatchQueue.main.asyncAfter(deadline: .now() + at) {
                // For whoever measures how long it takes from here.
                NSLog("inspection: now %@", String(step))
                self.step(parts[0].lowercased(), arg)
            }
            at += 1.5
        }
    }

    private static func paletteMode(_ name: String) -> AppState.PaletteMode? {
        switch name {
        case "agents":    .agents
        case "sessions":  .panes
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
        case "sound":
            let words = (arg ?? "").split(separator: " ")
            guard let effect = Sounds.Effect.allCases.first(where: { "\($0)" == words.first ?? "" }) else { return NSLog("inspection: no sound called %@", arg ?? "") }
            return Sounds.shared.sound(effect, words.last.flatMap { Int($0) } ?? 0)
        case "menu-bar":  return MenuBarItem.shared.inspect(open: arg == "open")
        case "menus":     return menus.forEach { m in
            NSLog("%@", "inspection: \(m.items.map { $0.isSeparatorItem ? "|" : Self.text($0) })")
        }
        case "pick":
            guard let m = menus.first(where: { $0.items.contains { $0.title == arg } }) else { return NSLog("inspection: no item %@", arg ?? "") }
            return m.performActionForItem(at: m.indexOfItem(withTitle: arg!))
        default: break
        }
        if let wc = app.shownWindows.last ?? app.windows.last { step(name, arg, in: wc) }
    }

    private func step(_ name: String, _ arg: String?, in wc: WindowController) {
        let state = wc.state
        switch name {
        case "settings":
            if let id = arg.flatMap(SettingsEntry.ID.init) { SettingsModel.shared.show(at: .entry(id)) }
            else { SettingsModel.shared.show(arg.flatMap(SettingsPage.init(named:))) }
        case "about":     AboutPanel.shared.show()
        case "permissions": PermissionsPanel.shared.show()
        case "auto-connect": AutoConnect.shared.set(arg != "off")
        case "tailscale": arg == "sign-out" ? TailnetModel.shared.asksSignOut = true : TailnetModel.shared.startSignIn()
        case "tabs":
            if let n = arg.flatMap(Int.init), state.tabs.indices.contains(n - 1) {
                state.tabOverview.pick(state.tabs[n - 1].id, state)
            } else if arg == "far" { state.tabOverview.pickFar(state) } else { state.tabOverview.open(state) }
        case "tab-out", "tab-back", "tab-go", "tab-close", "tab-drop":
            let words = (arg ?? "").split(separator: "@").map(String.init), n = words.first.flatMap(Int.init)
            guard let tab = n.map({ state.tabs.indices.contains($0 - 1) ? state.tabs[$0 - 1] : nil }) ?? state.chosenTab else { return }
            switch name {
            case "tab-out": app.moveOut(tab, of: state)
            case "tab-back": app.bringBack(tab, to: state)
            case "tab-go": state.reveal(tab)
            case "tab-close": state.closeTab(tab)
            default:
                let at = (words.last ?? "").split(separator: "x").compactMap { Double($0) }
                if at.count == 2 { state.endedDrag(of: tab, at: .init(x: at[0], y: at[1]), accepted: false) }
            }
        case "select":    arg.flatMap(Int.init).map(state.selectTab)
        case "in-tab":
            let parts = (arg ?? "").split(separator: ":", maxSplits: 1).map(String.init)
            if let out = app.tabWindows.last, let first = parts.first { step(first, parts.count > 1 ? parts[1] : nil, in: out) }
        case "tab-report": NSLog("inspection: %@", report())
        case "pill":      state.selectedTab?.paneTree.activePane?.pillPinned.toggle()
        case "copied", "pasted":
            state.selectedTab?.paneTree.activePane?.clip = Pane.Clip(pasted: name == "pasted", text: arg ?? "text")
        case "briefing":  state.openBriefing()
        case "palette":
            state.paletteOpen = true
            state.paletteMode = arg.flatMap(Self.paletteMode) ?? .commands
        case "agents":    state.openAgentCenter()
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
        case "restore":   arg.map { BackupStore.restore(from: URL(fileURLWithPath: $0)) }
        case "session-panel": state.openSessionPanel(arg.flatMap(SessionPage.init) ?? .timeline)
        case "review":    state.showBlock("review")
        case "todo":      state.showBlock("todo")
        case "checks":    state.showBlock("checks")
        case "sessions":
            state.paletteOpen = true
            state.paletteMode = .panes
        case "rename-session": state.beginRenameSession()
        case "rename-tab": state.selectedTab.map(state.beginRename)
        case "edit-group": state.beginRenameGroup(app.tabGroups.create().id)
        case "search":    state.openSearch(prefill: arg)
        case "notifications": state.notificationsOpen = true
        case "tailnet":   state.tailnetOpen = true
        case "transfers": Transfers.shared.open(in: state)
        case "alert":
            state.ask(DropAlert(topic: "Sessions", title: arg ?? "End “build”?",
                                message: "2 shells. Anything running in it stops.",
                                tone: .bad, buttons: ["End Session", "Cancel"])) { _ in }
        case "dismiss":
            state.paletteOpen = false
            state.searchOpen = false
            state.notificationsOpen = false
            state.tailnetOpen = false
            state.agentCenterOpen = false
            state.agentTools = nil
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
        case "tab":       state.newTab(arg)
        case "split":     state.splitSelected(direction: .horizontal)
        case "block":     state.openBlock(arg ?? "files")
        case "path":      if let arg, let p = state.selectedTab?.paneTree.activePane { state.open(path: arg, from: p) }
        case "editor":    state.toggleEditor()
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
        case "end-session": state.askToEndSession()
        case "drop":
            guard let arg, let pane = state.selectedTab?.paneTree.activePane else { return }
            let all = arg.split(separator: "|").map(String.init), first = all.first ?? ""
            let host = first.hasPrefix("/") ? nil : first.range(of: ":/").map { String(first[..<$0.lowerBound]) }
            let cargo = Cargo(host: host, paths: all.map { p in host.map { String(p.dropFirst($0.count + 1)) } ?? p })
            if let block = pane.content as? BlockHost, let drop = block.model.view?.drop { block.model.take(cargo, into: drop, moving: false) }
            else { _ = pane.controller?.onFileDrop?(cargo) }
        case "undo-close": state.reopenClosed()
        case "elements":  logElements(with: arg, in: wc.window)
        case "contrast":  Contrast.shared.force(arg != "off")
        case "scale":     arg.flatMap(Double.init).map { app.prefs.uiScale = $0 }
        case "read":
            guard let c = state.selectedTab?.paneTree.activePane?.controller else { return }
            arg.map { _ = c.performBindingAction($0) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { c.view.map(logText) }
        case "key":       arg.map { press($0, in: wc.window) }
        case "press":     arg.map { pressButton($0, in: wc.window) }
        case "click", "hit":
            // From the window's top left: a point as in its picture.
            let at = (arg ?? "").split(separator: "x").compactMap { Double($0) }
            guard at.count == 2, let content = wc.window.contentView else { return }
            let point = NSPoint(x: at[0], y: content.frame.height - at[1])
            if name == "click" { return click(point, in: wc.window) }
            var view = content.hitTest(point), way: [String] = []
            while let v = view { way.append("\(type(of: v)) \(NSStringFromRect(v.convert(v.bounds, to: nil)))"); view = v.superview }
            NSLog("inspection: hit %@", way.prefix(8).joined(separator: " < "))
        case "wheel":
            guard let content = wc.window.contentView, let lines = arg.flatMap(Int32.init), let screen = NSScreen.screens.first else { return }
            let at = NSPoint(x: content.frame.midX, y: content.frame.midY)
            guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0) else { return }
            // Without a window its place counts from the corner of the screen, and
            // who gets it here takes that for the window's.
            e.location = CGPoint(x: at.x, y: screen.frame.height - at.y)
            if let e = NSEvent(cgEvent: e) { content.hitTest(at)?.scrollWheel(with: e) }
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
        case "front":
            // A covered window stops its animations, and pictures show them
            // half done. Above others, without taking the keyboard.
            wc.window.level = .floating
            wc.window.orderFrontRegardless()
            News.shared.isWatched = { true }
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

    /// Every window with its tabs, and where the terminals of each really are.
    private func report() -> String {
        app.allWindows.map { wc in
            let s = wc.state
            let tabs = s.tabs.enumerated().map { i, tab -> String in
                let panes = tab.paneTree.root.leaves().map { p -> String in
                    let v = p.controller?.view, on = v?.window.map { "#\($0.windowNumber)" } ?? "nowhere"
                    return "\(Int(v?.bounds.width ?? 0))x\(Int(v?.bounds.height ?? 0)) in \(on)\(p.controller?.isVisible == true ? "" : " paused")\(v != nil && v?.window?.firstResponder === v ? " has the keyboard" : "")"
                }
                return "\(i + 1)\(tab.id == s.selectedID ? "*" : "")\(s.isAway(tab) ? " out" : "") [\(panes.joined(separator: "; "))]"
            }
            return "window #\(wc.window.windowNumber)\(s.home == nil ? "" : " of a tab")\(wc.isResting ? " resting" : "") “\(wc.window.title)” \(NSStringFromRect(wc.window.frame))\(wc.window.isKeyWindow ? " key" : ""): \(tabs.joined(separator: ", "))"
        }.joined(separator: " | ")
    }

    /// Synthesised, so that it needs neither the pointer nor the front.
    private func click(_ point: NSPoint, in window: NSWindow) {
        // The way the system's come: a table waits for the end of a click while
        // it is told of its beginning, and some clicks are seen on their way.
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
                .map { NSApp.postEvent($0, atStart: false) }
        }
    }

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
                return click(at, in: window)
            }
            next += (a.responds(to: Selector(("accessibilityChildren"))) ? a.value(forKey: "accessibilityChildren") as? [NSObject] : nil) ?? []
        }
        NSLog("inspection: no button called %@", title)
    }

    /// A line for each element: its role, its words, its state and its actions.
    private func logElements(with words: String?, in window: NSWindow) {
        NSApp.accessibilitySetValue(true, forAttribute: .init(rawValue: "AXEnhancedUserInterface"))
        NSLog("inspection: %@ has the keyboard", window.firstResponder.map { "\(type(of: $0))" } ?? "nothing")
        func read(_ e: NSObject, _ key: String) -> Any? { e.responds(to: Selector((key))) ? e.value(forKey: key) : nil }
        var next: [(NSObject, Int)] = window.contentView.map { [($0, 0)] } ?? []
        while let (e, depth) = next.popLast() {
            guard e is NSAccessibilityElementProtocol else { continue }
            let actions = (read(e, "accessibilityCustomActions") as? [NSAccessibilityCustomAction] ?? []).map(\.name)
            let said = ["accessibilityLabel", "accessibilityTitle", "accessibilityValue", "accessibilityHelp"]
                .compactMap { read(e, $0) }.map { "\($0)".prefix(200) }.filter { !$0.isEmpty }
            let isFocused = (e as? NSAccessibilityElementProtocol)?.isAccessibilityFocused?() == true
            let line = "\(read(e, "accessibilityRole") ?? "-") \(said)\(actions.isEmpty ? "" : " actions \(actions)")\(isFocused ? " FOCUSED" : "")"
            if !said.isEmpty || isFocused, words.map({ line.localizedCaseInsensitiveContains($0) }) ?? true {
                NSLog("inspection: %@%@", String(repeating: " ", count: min(depth, 12)), line)
            }
            next += (read(e, "accessibilityChildren") as? [NSObject] ?? []).reversed().map { ($0, depth + 1) }
        }
    }

    private func logText(of v: Ghostty.SurfaceView) {
        let start = CACurrentMediaTime(), text = v.accessibilityValue() as? String ?? "", took = (CACurrentMediaTime() - start) * 1000
        NSLog("inspection: “%@”, %d characters in %.2f ms, cursor on line %d at %@, selected “%@” %@", v.accessibilityLabel() ?? "", text.utf16.count, took,
              v.accessibilityInsertionPointLineNumber(), NSStringFromRange(v.accessibilitySelectedTextRange()), v.accessibilitySelectedText() ?? "",
              NSStringFromRect(v.accessibilityFrame(for: v.accessibilitySelectedTextRange())))
        var line = 0
        while case let r = v.accessibilityRange(forLine: line), r.location != NSNotFound {
            let f = v.accessibilityFrame(for: NSRange(location: r.location, length: max(0, r.length - 1)))
            // The middle of its first character has to lead back to it.
            let back = v.accessibilityRange(for: NSPoint(x: f.minX + 2, y: f.midY)).location
            NSLog("inspection: %d %@ %@ %@ %@", line, NSStringFromRange(r), NSStringFromRect(f), back == r.location ? "=" : "≠ \(back)", v.accessibilityString(for: r)?.debugDescription ?? "nil")
            line += 1
        }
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
    private func press(_ key: String, in shown: NSWindow) {
        if key.contains("+") || key.count == 1, let c = try? KeyChord(parsing: key) { return press(c, in: shown) }
        guard let window = NSApp.keyWindow ?? (AppDelegate.inBackground ? shown : nil) else {
            return clog("conterm: no key window for \(key)")
        }
        let named: [String: (String, UInt16)] = ["esc": ("\u{1b}", 53), "return": ("\r", 36), "left": ("\u{F702}", 123),
                                                 "right": ("\u{F703}", 124), "down": ("\u{F701}", 125), "up": ("\u{F700}", 126), "delete": ("\u{7f}", 51),
                                                 "tab": (key.contains("⇧") ? "\u{19}" : "\t", 48), "space": (" ", 49), "f2": ("\u{F705}", 120)]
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
    private func press(_ c: KeyChord, in shown: NSWindow) {
        let codes: [String: UInt16] = ["a": 0, "s": 1, "d": 2, "h": 4, "g": 5, "x": 7, "y": 16, "r": 15, "n": 45, "l": 37,
                                       "e": 14, "z": 6, "c": 8, "v": 9, "w": 13, "u": 32]
        guard let window = NSApp.keyWindow ?? (AppDelegate.inBackground ? shown : nil), let code = codes[c.key] else {
            return clog("conterm: can't press \(c.key)")
        }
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
