import AppKit
import CxCore

/// What was put aside, the newest last, each under a key of its own. It holds so
/// many and no longer than that, and says what has to go for it.
struct Shelf<Key: Equatable, Item> {
    let most: Int, life: TimeInterval
    private(set) var all: [(key: Key, item: Item, since: Date)] = []

    init(most: Int, life: TimeInterval) { (self.most, self.life) = (most, life) }

    mutating func put(_ item: Item, _ key: Key, now: Date = Date()) -> [Item] {
        let before = take(key)
        all.append((key, item, now))
        let over = all.prefix(max(0, all.count - most)).map(\.item)
        all.removeFirst(over.count)
        return [before].compactMap { $0 } + over
    }
    mutating func take(_ key: Key) -> Item? { take { k, _ in k == key } }
    mutating func take(where fits: (Key, Item) -> Bool) -> Item? {
        all.firstIndex { fits($0.key, $0.item) }.map { all.remove(at: $0).item }
    }
    mutating func takeOld(now: Date = Date()) -> [Item] {
        let old = all.filter { now.timeIntervalSince($0.since) >= life }.map(\.item)
        all.removeFirst(old.count)
        return old
    }
    mutating func takeAll() -> [Item] { defer { all = [] }; return all.map(\.item) }
}

/// The sessions that windows have gone over from, with their terminals as they
/// were. Going back to one is as quick as changing tabs, also on another
/// machine, where every terminal would have to be connected anew.
///
/// For everything else such a session is closed: it is recorded, listed with the
/// others, and not among `windows`. Its terminals rest, so that it has no say in
/// how large its shells are for who looks at them elsewhere; see `Rest`.
@MainActor
final class KeptSessions {
    struct Key: Equatable { var id: UUID, host: String? }

    private var shelf = Shelf<Key, WindowController>(most: 3, life: 30 * 60)
    private let close: @MainActor (WindowController) -> Void
    private var pressure: (any DispatchSourceMemoryPressure)?
    /// Each look at how old they are; only the last one counts.
    private var looks = 0

    init(close: @escaping @MainActor (WindowController) -> Void) {
        self.close = close
        let p = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        p.setEventHandler { [weak self] in MainActor.assumeIsolated { self?.letGo() } }
        p.resume()
        pressure = p
    }

    var all: [WindowController] { shelf.all.map(\.item) }
    func has(_ id: String, on host: String?) -> Bool { all.contains { $0.state.sessionID.uuidString == id && $0.state.host == host } }
    var machines: Set<String> { all.reduce(into: []) { $0.formUnion($1.state.machines) } }

    private static func key(_ wc: WindowController) -> Key { .init(id: wc.state.sessionID, host: wc.state.host) }

    /// `after`: until then it still fades from sight.
    func keep(_ wc: WindowController, after delay: TimeInterval) {
        shelf.put(wc, Self.key(wc)).forEach(close)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak wc] in
            guard let self, let wc, all.contains(where: { $0 === wc }) else { return }
            wc.state.rest(true)
        }
        lookLater()
    }

    /// For a window to show again. It is no longer kept here.
    func take(_ id: String?, pane: UUID?, on host: String?) -> WindowController? {
        let id = id.flatMap(UUID.init(uuidString:))
        guard let wc = shelf.take(where: { key, wc in
            key.host == host && (id.map { $0 == key.id } ?? pane.map { wc.state.pane(id: $0) != nil } ?? false)
        }) else { return nil }
        wc.state.rest(false)
        return wc
    }

    /// Its last shell has ended and closed the window it rests in.
    func drop(_ window: NSWindow?) -> Bool {
        guard let window, let wc = shelf.take(where: { $1.window === window }) else { return false }
        // AppKit is closing it here.
        DispatchQueue.main.async { [self] in close(wc) }
        return true
    }
    func letGo(_ id: UUID) { shelf.take { key, _ in key.id == id }.map(close) }
    func letGo() { shelf.takeAll().forEach(close) }

    private func lookLater() {
        looks += 1
        let this = looks
        DispatchQueue.main.asyncAfter(deadline: .now() + shelf.life + 1) { [weak self] in
            guard let self, looks == this || !shelf.all.isEmpty else { return }
            shelf.takeOld().forEach(close)
        }
    }
}

extension AppState {
    /// Out of sight for a while, or back; see `KeptSessions`.
    func rest(_ isOut: Bool) { tabs.flatMap { $0.paneTree.root.leaves() }.forEach { $0.content?.rest(isOut) } }

    /// Opened for a look and left without a key typed in it: it ends then.
    var isUnused: Bool {
        let panes = tabs.flatMap { $0.paneTree.root.leaves() }
        return isFresh && sessionLabel == nil && panes.count == 1 && !panes[0].wasUsed && panes[0].host == nil
    }
}

extension AppDelegate {
    /// Without a server its shells would end with it, and one that has tabs out
    /// stays open anyway.
    private func canKeep(_ wc: WindowController) -> Bool { CxServer.toolPath != nil && !wc.state.isUnused && !wc.state.tabs.isEmpty }

    /// Whether the window of `old` is given away by one that stays in memory.
    func staysAside(_ old: WindowController) -> Bool { old.state.closeOutcome == .detach && (old.state.hasTabsOut || canKeep(old)) }

    /// The window has gone over to another session. This one is closed, as far as
    /// anybody can tell, and at hand.
    func putAside(_ wc: WindowController) {
        wc.state.closeOutcome = .detach
        wc.state.undoClose.flush()
        sessions.settle(wc)
        wc.state.answerDropAlert()
        // An answer that is still on its way is for the window it had.
        wc.state.trip += 1
        Transfers.shared.closed(wc.state)
        wc.window.delegate = self
        windows.removeAll { $0 === wc }
        kept.keep(wc, after: WindowController.faded)
        DetachedSessions.shared.refreshSoon()
        watchRemoteHosts()
        AgentCenter.shared.noteAgentActivity()
    }

    /// Shows one that was put aside, in the window of `old` or else its own. False
    /// if there is none.
    func bringKept(_ id: String?, pane: UUID?, on host: String?, instead old: AppState?) -> Bool {
        guard let wc = kept.take(id, pane: pane, on: host) else { return false }
        ClosedSessions.shared.release(wc.state.sessionID.uuidString)
        wc.window.delegate = self
        windows.append(wc)
        // Before anything counts who waits: they would seem to begin anew.
        sessions.catchUp(back: wc.state)
        bring(wc, to: pane, instead: old)
        // What was done to it from another device comes with the answer.
        SessionStore.forgetSent(wc.state.sessionID.uuidString)
        CxServer.layoutChanged()
        DetachedSessions.shared.refreshSoon()
        watchRemoteHosts()
        AgentCenter.shared.noteAgentActivity()
        return true
    }

    func closeKept(_ wc: WindowController) {
        wc.window.delegate = nil
        let tabs = wc.state.tabs
        tabs.flatMap { $0.paneTree.root.leaves() }.forEach { $0.content?.close() }
        wc.window.close()
        // A tab's view holds the state that holds the tab.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [window = wc.window] in
            tabs.forEach { $0.view = nil }
            window.contentView = nil
        }
        watchRemoteHosts()
    }
}
