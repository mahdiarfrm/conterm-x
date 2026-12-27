import CxCore
import Foundation

/// The pages of the panel about a session.
enum SessionPage: String, CaseIterable, Identifiable {
    case timeline, sharing, copies
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

/// What the server of a window's session knows of it besides its layout: what
/// happened in it, who else may see it and which machines keep a copy. Asked
/// for again and again while its panel is open.
@MainActor
final class SessionDetails: ObservableObject {
    @Published private(set) var moments: [Cx.Moment]?
    @Published private(set) var shares: [Cx.Share] = []
    @Published private(set) var mirrors: [Cx.Mirror] = []
    /// What went wrong last, and what is being done, in words.
    @Published var problem: String?
    @Published private(set) var doing: String?
    /// A copy that was just made, for a button that leads there.
    @Published private(set) var copied: (host: String, session: String)?

    let session: String
    /// The machine that keeps the session, when not this one.
    let host: String?
    private let label: String?

    init(_ state: AppState) {
        session = state.sessionID.uuidString
        host = state.host
        label = state.sessionLabel
    }

    // MARK: Looking

    func refresh() async {
        var r = Cx.Request(op: .timeline, id: session)
        r.lines = 300
        do {
            let all = try await CxServer.ask(r, on: host).timeline ?? []
            if all != moments { moments = all }
        } catch { if moments == nil { problem = "\(error)" } }
        // Who may see it and where it is copied to is decided at the machine
        // that keeps it.
        guard host == nil else { return }
        if let all = try? await CxServer.ask(.init(op: .share)).shares { take(all) }
        if let all = try? await CxServer.ask(.init(op: .mirror)).mirrors { take(all) }
    }
    private func take(_ all: [Cx.Share]) {
        let mine = all.filter { $0.session == session }
        if mine != shares { shares = mine }
    }
    private func take(_ all: [Cx.Mirror]) {
        let mine = all.filter { $0.session == session && $0.to != nil }
        if mine != mirrors { mirrors = mine }
    }

    /// Whether it brought back what an undo had taken away. An undo can itself
    /// be undone, so what counts is how many there are down to the change that
    /// was made by hand.
    nonisolated static func isRedo(_ c: LayoutChange, in all: [Cx.Moment]) -> Bool {
        var (at, steps) = (c, 0)
        // Always further back, whatever another machine's record says.
        while let n = at.undoes, n < at.revision {
            steps += 1
            guard let next = all.lazy.compactMap(\.change).first(where: { $0.revision == n }) else { break }
            at = next
        }
        return steps > 0 && steps.isMultiple(of: 2)
    }

    /// "claude attention", as the server records it, in words for a person.
    nonisolated static func agentWords(_ recorded: String?) -> String {
        let parts = (recorded ?? "").split(separator: " ").map(String.init)
        guard parts.count == 2, let phase = Cx.Agent.Phase(rawValue: parts[1]) else { return recorded ?? "An agent" }
        return DetachedSessions.says(Cx.Agent(tool: parts[0], phase: phase))
    }

    // MARK: Doing

    /// One thing at a time. The panel shows `what` meanwhile.
    private func work(_ what: String, _ body: @escaping () async throws -> Void) {
        guard doing == nil else { return }
        doing = what
        problem = nil
        Task {
            do { try await body() } catch { problem = "\(error)" }
            doing = nil
            await refresh()
        }
    }

    /// The window learns of it as it does of any change from elsewhere.
    func undo(again: Bool = false) {
        work(again ? "Redoing" : "Undoing") { [self] in
            var r = Cx.Request(op: .undo, id: session)
            if again { r.on = false }
            _ = try await CxServer.ask(r, on: host)
        }
    }

    /// Another session that begins as this one was then.
    func branch(at number: UInt64, open: @escaping (_ session: String) -> Void) {
        work("Branching") { [self] in
            var r = Cx.Request(op: .branch, id: session)
            r.number = number
            guard let new = try await CxServer.ask(r, on: host, timeoutMS: 30_000).session else { throw CxSocket.Failure("The server gave nothing") }
            open(new)
        }
    }

    func share(with who: String, typing: Bool, for span: TimeInterval?) {
        work("Sharing") { [self] in
            var r = Cx.Request(op: .share)
            r.on = true
            r.share = .init(session: session, who: who, typing: typing, until: span.map { Date() + $0 })
            take(try await CxServer.ask(r).shares ?? [])
        }
    }
    func stopSharing(with who: String) {
        work("Ending") { [self] in
            var r = Cx.Request(op: .share)
            r.on = false
            r.sessionID = session
            r.text = who
            take(try await CxServer.ask(r).shares ?? [])
        }
    }

    /// As it is now, once. The two go their own ways from there.
    func copy(to there: String?) {
        work("Copying") { [self] in
            guard let parcel = try await CxServer.ask(.init(op: .pack, id: session), on: host, timeoutMS: 30_000).parcel else {
                throw CxSocket.Failure("The server gave nothing")
            }
            var r = Cx.Request(op: .unpack)
            r.parcel = parcel
            // Its paths and programs are another machine's.
            r.elsewhere = host != nil ? true : nil
            guard let new = try await CxServer.ask(r, on: there, timeoutMS: 60_000).session else { throw CxSocket.Failure("The server gave nothing") }
            if let there { RemoteHosts.shared.remember(there) }
            copied = (there ?? "", new)
        }
    }

    /// A copy that follows this one until it is needed.
    func keep(on there: String) {
        work("Starting") { [self] in
            var r = Cx.Request(op: .mirror, id: session)
            r.text = "start"
            r.host = there
            _ = try await CxServer.ask(r)
        }
    }
    func stopKeeping(_ m: Cx.Mirror) {
        guard let there = m.to else { return }
        work("Ending") { [self] in
            var r = Cx.Request(op: .mirror, id: session)
            r.text = "stop"
            r.host = there
            let gone = try await CxServer.ask(r).mirrors ?? []
            // One that somebody opened there is a session of its own by now.
            guard gone.contains(where: { $0.id == m.id && $0.taken != true }) else { return }
            var d = Cx.Request(op: .mirror, id: m.id)
            d.text = "remove"
            do { _ = try await CxServer.ask(d, on: there, timeoutMS: 10_000) } catch {
                throw CxSocket.Failure("It is no longer kept up to date, but the copy on \(CxRemote.display(there)) is still there: \(error)")
            }
        }
    }
}

extension CxServer {
    /// Asks the server here, or that of another machine, and waits without
    /// holding up a window. Throws what it says went wrong.
    static func ask(_ r: Cx.Request, on host: String? = nil, timeoutMS: Int32 = 15_000) async throws -> Cx.Reply {
        let path = socketPath
        let reply = try await Task.detached(priority: .userInitiated) {
            guard let fd = try host.map({ try CxRemote.connect($0, unattended: true) }) ?? CxSocket.connect(path) else {
                throw CxSocket.Failure("The server isn't running")
            }
            defer { close(fd) }
            return try CxSocket.call(fd, r, timeoutMS: timeoutMS)
        }.value
        guard reply.ok else {
            let why = reply.error ?? "It was refused"
            throw CxSocket.Failure(why == "unreadable request" ? "The Conterm X there is too old for this. Update it first." : why)
        }
        return reply
    }
}
