import AppKit
import Combine

/// Conterm X in the menu bar: the logo's X, with how many agents wait for
/// you beside it, over a menu of the agents, the windows and the usual ways in.
@MainActor final class MenuBarItem: NSObject, NSMenuDelegate {
    static let shared = MenuBarItem()

    private var item: NSStatusItem?
    private var watch: AnyCancellable?
    private var app: AppDelegate? { NSApp?.delegate as? AppDelegate }

    /// Shows the item for as long as the setting asks for it.
    func follow(_ prefs: Preferences) {
        watch = prefs.$menuBarItem.removeDuplicates().sink { [weak self] on in
            MainActor.assumeIsolated { on ? self?.show() : self?.hide() }
        }
    }

    private func show() {
        guard item == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.image = Self.mark
        item.button?.imagePosition = .imageLeading
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        self.item = item
        refresh()
    }

    /// For CONTERM_OPEN_ON_LAUNCH.
    func inspect(open: Bool) {
        show()
        if open { item?.button?.performClick(nil) }
    }

    private func hide() {
        item.map(NSStatusBar.system.removeStatusItem)
        item = nil
    }

    /// The count beside the X.
    func refresh() {
        guard let button = item?.button else { return }
        let waiting = WaitingAgents.shared.count
        let title = waiting > 0 ? "\(waiting)" : ""
        if button.title != title { button.title = title }
        button.setAccessibilityLabel(waiting > 0 ? "Conterm X, \(waiting) waiting for you" : "Conterm X")
    }

    // MARK: - Menu

    private typealias Place = (window: WindowController, tab: Tab, pane: Pane)

    /// Every pane with an agent, those that need you first.
    private var agents: [Place] {
        let all: [Place] = (app?.windows ?? []).flatMap { wc in
            wc.state.tabs.flatMap { tab in tab.paneTree.root.leaves().map { (wc, tab, $0) } }
        }.filter { $0.pane.agent.phase != .idle }
        return all.filter { $0.pane.agent.phase == .attention } + all.filter { $0.pane.agent.phase != .attention }
    }

    /// Built as it opens, so it holds nothing while closed.
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if let away = app?.away {
            menu.addItem(.sectionHeader(title: "Running in the Background"))
            if !away.windows.isEmpty {
                let count = away.windows.count
                add(to: menu, count == 1 ? "Show Window" : "Show \(count) Windows", "macwindow.on.rectangle") { [weak self] in
                    self?.app?.comeBack()
                    if !AppDelegate.inBackground { NSApp.activate(ignoringOtherApps: true) }
                }
            }
            menu.addItem(.separator())
        }
        let agents = agents, unseen = app?.away == nil ? [] : DetachedSessions.shared.agents
        if !agents.isEmpty || !unseen.isEmpty {
            menu.addItem(.sectionHeader(title: "Agents"))
            for place in agents {
                add(to: menu, place.pane.agent,
                    subtitle: TabName(place.tab).full) { [weak self] in self?.go(to: place) }
            }
            for agent in unseen {
                add(to: menu, agent.status,
                    subtitle: agent.about) { [weak self] in self?.app?.show(agent.place) }
            }
            menu.addItem(.separator())
        }
        if let windows = app?.windows, !windows.isEmpty {
            menu.addItem(.sectionHeader(title: "Windows"))
            for wc in windows {
                let tabs = wc.state.tabs.count
                let name = wc.state.sessionLabel ?? wc.state.chosenTab.map { TabName($0).full } ?? "Conterm X"
                add(to: menu, name, "macwindow", subtitle: tabs == 1 ? nil : "\(tabs) tabs") { [weak self] in
                    self?.front(wc)
                }
            }
            menu.addItem(.separator())
        }
        add(to: menu, "New Window", "macwindow.badge.plus") { [weak self] in
            self?.app?.newWindow(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        add(to: menu, "Settings…", "gearshape") { [weak self] in
            NSApp.activate(ignoringOtherApps: true)
            self?.app?.openSettings(nil)
        }
        menu.addItem(.separator())
        // In the background the first quit has been, and this one ends the app.
        let isAway = app?.away != nil
        add(to: menu, isAway ? "Quit Completely" : "Quit Conterm X", nil) {
            // To come forward for a question. Without windows there is none, and
            // coming forward would open them.
            if !isAway { NSApp.activate(ignoringOtherApps: true) }
            NSApp.terminate(nil)
        }
    }

    private func add(to menu: NSMenu, _ agent: AgentStatus, subtitle: String?, run: @escaping @MainActor () -> Void) {
        let asks = agent.phase == .attention
        add(to: menu, agent.label, asks ? "exclamationmark.bubble" : agent.tool.fallbackSymbol, mark: asks ? nil : agent.tool.menuMark, subtitle: subtitle, run: run)
    }
    private func add(to menu: NSMenu, _ title: String, _ symbol: String?, mark: NSImage? = nil, subtitle: String? = nil,
                     run: @escaping @MainActor () -> Void) {
        let row = NSMenuItem(title: title, action: #selector(pick(_:)), keyEquivalent: "")
        row.target = self
        row.representedObject = Action(run: run)
        row.image = mark ?? symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        if #available(macOS 14.4, *) { row.subtitle = subtitle }
        menu.addItem(row)
    }

    private final class Action {
        let run: @MainActor () -> Void
        init(run: @escaping @MainActor () -> Void) { self.run = run }
    }

    @objc private func pick(_ sender: NSMenuItem) { (sender.representedObject as? Action)?.run() }

    private func front(_ wc: WindowController) {
        NSApp.activate(ignoringOtherApps: true)
        if wc.window.isMiniaturized { wc.window.deminiaturize(nil) }
        wc.window.makeKeyAndOrderFront(nil)
    }

    private func go(to place: Place) {
        NSApp.activate(ignoringOtherApps: true)
        place.window.state.reveal(place.tab, place.pane)
    }

    // MARK: - Mark

    /// The X of the logo (`scripts/wordmark.swift`), filled flat: a template,
    /// which the menu bar colours itself. Its hairlines are a little heavier,
    /// or they would fade at this size.
    static let mark: NSImage = {
        let size = NSSize(width: 17, height: 16)
        let image = NSImage(size: size, flipped: false) { rect in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            let side: CGFloat = 14, scale = side / 100
            c.translateBy(x: (rect.width - side) / 2, y: (rect.height - side) / 2)
            c.scaleBy(x: scale, y: scale)
            let x = letter()
            c.setFillColor(.black)
            c.setStrokeColor(.black)
            c.setLineWidth(4)
            c.setLineJoin(.round)
            c.addPath(x)
            c.drawPath(using: .fillStroke)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Conterm X"
        return image
    }()

    /// A serif X on a 100 x 100 square: one heavy stroke, one hairline, slab
    /// feet that curve into the stems along the stems' own edges.
    private static func letter() -> CGPath {
        func stroke(_ top: ClosedRange<CGFloat>, _ bottom: ClosedRange<CGFloat>) -> CGPath {
            let p = CGMutablePath()
            p.addLines(between: [CGPoint(x: top.lowerBound, y: 99), CGPoint(x: top.upperBound, y: 99),
                                 CGPoint(x: bottom.upperBound, y: 1), CGPoint(x: bottom.lowerBound, y: 1)])
            p.closeSubpath()
            return p
        }
        func foot(_ slab: ClosedRange<CGFloat>, _ stem: ClosedRange<CGFloat>, lean: CGFloat, top: Bool) -> CGPath {
            let y = { (v: CGFloat) in top ? 100 - v : v }
            let depth: CGFloat = 13, s = lean * (depth - 1), near = lean * 1.6
            let p = CGMutablePath()
            p.move(to: CGPoint(x: slab.lowerBound, y: y(0)))
            p.addLine(to: CGPoint(x: slab.upperBound, y: y(0)))
            p.addLine(to: CGPoint(x: slab.upperBound, y: y(2.6)))
            p.addQuadCurve(to: CGPoint(x: stem.upperBound + s, y: y(depth)), control: CGPoint(x: stem.upperBound + near, y: y(2.6)))
            p.addLine(to: CGPoint(x: stem.lowerBound + s, y: y(depth)))
            p.addQuadCurve(to: CGPoint(x: slab.lowerBound, y: y(2.6)), control: CGPoint(x: stem.lowerBound + near, y: y(2.6)))
            p.closeSubpath()
            return p
        }
        let heavy = stroke(10...35, 65...90), hair = stroke(77...85, 13...21)
        return heavy.union(hair)
            .union(foot(0...45, 10...35, lean: 0.561, top: true)).union(foot(55...100, 65...90, lean: -0.561, top: false))
            .union(foot(62...97, 77...85, lean: -0.653, top: true)).union(foot(2...37, 13...21, lean: 0.653, top: false))
    }
}
