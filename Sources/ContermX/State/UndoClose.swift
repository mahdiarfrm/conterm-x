import Foundation

/// The tabs and panes closed in one window a moment ago. Their shells run on
/// for some seconds, so closing the wrong one costs nothing; then they end.
@MainActor
final class UndoClose: ObservableObject {
    static let life: TimeInterval = 10

    enum What {
        case tab(Tab, index: Int)
        case pane(Pane, PaneTree.Place)
    }

    struct Closed: Identifiable {
        let id = UUID()
        let what: What
        let at = Date()

        @MainActor var panes: [Pane] {
            switch what {
            case .tab(let tab, _): tab.paneTree.root.leaves()
            case .pane(let pane, _): [pane]
            }
        }
        var isTab: Bool { if case .tab = what { true } else { false } }
    }

    /// The newest last.
    @Published private(set) var closed: [Closed] = []

    private let host: String?
    private let life: TimeInterval
    private let canKeep: Bool
    private let end: (UUID, String?) -> Void

    init(host: String?) {
        self.host = host
        life = Self.life
        // Without the server a shell ends with its terminal.
        canKeep = CxServer.toolPath != nil
        end = Self.kill
    }

    init(life: TimeInterval, end: @escaping (UUID) -> Void) {
        host = nil
        self.life = life
        canKeep = true
        self.end = { id, _ in end(id) }
    }

    func keep(_ what: What) {
        guard canKeep else { return }
        let entry = Closed(what: what)
        for pane in entry.panes { Self.waiting[pane.id] = .some(pane.host ?? host) }
        closed.append(entry)
        DispatchQueue.main.asyncAfter(deadline: .now() + life) { [weak self] in
            MainActor.assumeIsolated { self?.expire(entry.id) }
        }
    }

    func takeLast() -> Closed? {
        guard let entry = closed.popLast() else { return nil }
        for pane in entry.panes { Self.waiting[pane.id] = nil }
        return entry
    }

    private func expire(_ id: UUID) {
        guard let i = closed.firstIndex(where: { $0.id == id }) else { return }
        finish(closed.remove(at: i))
    }

    /// Ends them now: the window goes, or the app.
    func flush() {
        let all = closed
        closed = []
        all.forEach(finish)
    }

    private func finish(_ entry: Closed) {
        for pane in entry.panes {
            Self.waiting[pane.id] = nil
            end(pane.id, pane.host ?? host)
        }
    }

    // MARK: - Every window's

    /// The shells waiting to be ended, and the machine each is on. Written
    /// down, so a crash in those seconds leaves none running unseen.
    private(set) static var waiting: [UUID: String?] = [:] {
        didSet {
            guard InstanceState.ownsSession else { return }
            let list = waiting.map { [$0.key.uuidString, $0.value ?? ""] }
            if list.isEmpty { InstanceState.defaults.removeObject(forKey: key) }
            else { InstanceState.defaults.set(list, forKey: key) }
        }
    }
    private static let key = "conterm.closingShells"

    /// At launch, before any window: those a crash left behind.
    static func endLeftovers() {
        guard InstanceState.ownsSession,
              let list = InstanceState.defaults.array(forKey: key) as? [[String]] else { return }
        InstanceState.defaults.removeObject(forKey: key)
        for entry in list where entry.count == 2 {
            guard let pane = UUID(uuidString: entry[0]) else { continue }
            kill(pane, on: entry[1].isEmpty ? nil : entry[1])
        }
    }

    private static func kill(_ pane: UUID, on host: String?) {
        guard let host else { return CxServer.kill(pane) }
        RemoteHosts.shared.kill(pane, on: host)
        CxServer.layoutChanged()
    }
}
