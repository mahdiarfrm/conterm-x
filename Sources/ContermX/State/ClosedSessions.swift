import CxCore
import Foundation

/// The sessions that ended with their last tab a moment ago. Like a closed
/// tab's, their shells run on for some seconds, so that the window can come
/// back. The app's and not a window's: theirs is gone.
@MainActor
final class ClosedSessions: ObservableObject {
    struct Closed: Identifiable, Codable, Equatable {
        struct Shell: Codable, Equatable {
            var id: String
            var host: String?
        }

        /// The session's.
        let id: String
        let host: String?
        let shells: [Shell]
        var at = Date()
        /// Somebody else had it open, or may have, and it was to end for them too.
        var wasShared: Bool?
    }

    static let shared = ClosedSessions(life: UndoClose.life, isInUse: isAttached, end: end)

    /// The newest last. Written down, so a crash in those seconds leaves none
    /// running unseen.
    @Published private(set) var closed: [Closed] = [] {
        didSet {
            guard keepsRecord, InstanceState.ownsSession else { return }
            if closed.isEmpty { InstanceState.defaults.removeObject(forKey: Self.key) }
            else { InstanceState.defaults.set(try? JSONEncoder().encode(closed), forKey: Self.key) }
        }
    }

    private static let key = "conterm.closingSessions"
    private let life: TimeInterval
    private let keepsRecord: Bool
    private let isInUse: @MainActor (Closed, @escaping @MainActor (Bool) -> Void) -> Void
    private let end: @MainActor (Closed) -> Void

    init(life: TimeInterval, keepsRecord: Bool = true,
         isInUse: @escaping @MainActor (Closed, @escaping @MainActor (Bool) -> Void) -> Void, end: @escaping @MainActor (Closed) -> Void) {
        self.life = life
        self.keepsRecord = keepsRecord
        self.isInUse = isInUse
        self.end = end
    }

    func keep(_ session: Closed) {
        closed.append(session)
        DispatchQueue.main.asyncAfter(deadline: .now() + life) { [weak self] in
            MainActor.assumeIsolated { self?.expire(session) }
        }
    }

    /// It is open again, whichever way, and must not end.
    func release(_ id: String) {
        if closed.contains(where: { $0.id == id }) { closed.removeAll { $0.id == id } }
    }

    private func expire(_ session: Closed) {
        guard closed.contains(session) else { return }
        // Another device may have opened it meanwhile.
        isInUse(session) { [weak self] inUse in
            // Or this one, while the answer was on its way.
            guard let self, closed.contains(session) else { return }
            closed.removeAll { $0 == session }
            if !inUse || session.wasShared == true { end(session) }
        }
    }

    /// Ends them now: the app goes.
    func flush() {
        let all = closed
        closed = []
        all.forEach(end)
    }

    /// At launch, before any window: those a crash left behind.
    static func endLeftovers() {
        guard InstanceState.ownsSession, let data = InstanceState.defaults.data(forKey: key) else { return }
        InstanceState.defaults.removeObject(forKey: key)
        (try? JSONDecoder().decode([Closed].self, from: data))?.forEach { s in
            // Another device may have opened it since.
            isAttached(s) { if !$0 || s.wasShared == true { end(s) } }
        }
    }

    // MARK: - On the servers

    private static func isAttached(_ session: Closed, then: @escaping @MainActor (Bool) -> Void) {
        guard let host = session.host else { return then((CxServer.session(session.id)?.attached ?? 0) > 0) }
        // One that can't be asked gets the request to end once it is back.
        RemoteHosts.shared.session(session.id, on: host) { then(((try? $0.get())?.attached ?? 0) > 0) }
    }

    static func end(_ session: Closed) {
        for shell in session.shells {
            if let host = shell.host, let id = UUID(uuidString: shell.id) { RemoteHosts.shared.kill(id, on: host) }
        }
        let panes = session.shells.filter { $0.host == nil }.map(\.id)
        if let host = session.host { RemoteHosts.shared.end(session.id, panes: panes, on: host) }
        // Also then: this Mac's own shells in it are with the server here.
        CxServer.end(session.id, panes: panes)
        SessionStore.forgetSent(session.id)
        CxServer.layoutChanged()
        DetachedSessions.shared.refreshSoon()
    }
}

extension ClosedSessions.Closed {
    @MainActor init(_ state: AppState) {
        self.init(id: state.sessionID.uuidString, host: state.host,
                  shells: state.tabs.flatMap { $0.paneTree.root.leaves() }.map { .init(id: $0.id.uuidString, host: $0.host) })
    }
}
