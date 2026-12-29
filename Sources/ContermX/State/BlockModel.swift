import AppKit
import CxCore

/// A block of any type but the terminal, as a pane shows it: what it says of
/// itself, asked for again whenever its state changes. The app knows no type;
/// it draws the description and sends back the calls in it.
@MainActor final class BlockModel: ObservableObject {
    let id: UUID, type: String
    /// The machine it is on, when not this one.
    let host: String?
    @Published private(set) var view: BlockView?
    /// Its state, for a page that it wrote.
    @Published private(set) var state = JSON.object([:])
    /// Why it can't be seen, or why the last call was refused.
    @Published private(set) var problem: String?
    @Published private(set) var ended = false
    /// Narrows the rows, while it is not nil.
    @Published var filter: String?
    @Published var selection: String?
    var selected: BlockView.Row? { rows.first { $0.id == selection } }
    /// Counts the times the keyboard was given to it.
    @Published private(set) var focused = 0
    /// Its folder has changed: where a pane split off it begins.
    var onFolder: ((String) -> Void)?
    var onView: ((BlockView) -> Void)?

    private var asking = false, again = false
    private static let all = NSHashTable<BlockModel>.weakObjects()

    init(id: UUID, type: String, host: String?) {
        self.id = id; self.type = type; self.host = host
        Self.all.add(self)
    }

    var rows: [BlockView.Row] {
        let all = view?.rows ?? []
        guard let filter, !filter.isEmpty else { return all }
        return all.filter { $0.title.localizedCaseInsensitiveContains(filter) }
    }

    func focus() { focused += 1 }

    // MARK: What the server says

    /// Hands an event to the block it is about, if a pane shows it.
    static func take(_ e: Cx.Event, from host: String?) {
        guard e.event == .block, let id = e.block.flatMap(UUID.init(uuidString:)) else { return }
        for m in all.allObjects where m.id == id && m.host == host { m.take(e) }
    }
    /// Events may have been missed.
    static func reconnected(to host: String?) {
        for m in all.allObjects where m.host == host { m.refresh() }
    }

    private func take(_ e: Cx.Event) {
        guard e.name == "changed" else { return }
        if let folder = e.data?["state"]?["folder"]?.text { onFolder?(folder) }
        refresh()
    }

    /// Many changes in a row are one question, and one more after its answer.
    func refresh() {
        guard !asking else { again = true; return }
        asking = true
        ask(.init(.inspect, id: id.uuidString)) { [weak self] r in
            guard let self, case .success(let info) = r, info.ok else { self?.settle(r); return }
            if let now = info.blocks?.first?.state, now != state { state = now }
            if let folder = state["folder"]?.text { onFolder?(folder) }
            guard let contract = info.contract, contract.isVisible else {
                return settle(.failure(CxSocket.Failure("\(type) has nothing to show")))
            }
            ask(.init(.call, id: id.uuidString, method: BlockView.method.name)) { [weak self] r in self?.settle(r, contract) }
        }
    }

    private func settle(_ r: Result<Cx.Reply, any Error>, _ contract: BlockContract? = nil) {
        switch r {
        case .success(let reply) where reply.ok:
            do {
                guard let contract, let v = reply.result else { break }
                let new = try BlockView(v, of: contract)
                if view != nil, view?.title != new.title { filter = nil; selection = nil }
                if view != new { view = new }
                onView?(new)
                problem = nil
            } catch { problem = "\(error)" }
        case .success(let reply):
            problem = reply.error ?? "It gave no answer"
            ended = reply.error?.hasPrefix("no such block") == true
        case .failure(let e): problem = "\(e)"
        }
        asking = false
        if again { again = false; refresh() }
    }

    // MARK: What is done with it

    func call(_ c: BlockView.Call) {
        ask(.init(.call, id: id.uuidString, method: c.method, args: c.args)) { [weak self] r in
            guard let self else { return }
            switch r {
            case .success(let reply) where !reply.ok: Sounds.play(.error); problem = reply.error
            case .failure(let e): Sounds.play(.error); problem = "\(e)"
            // A call that changes nothing tells of no change.
            default: refresh()
            }
        }
    }

    func say(_ why: String) { problem = why }

    /// The same for a page, which wants to know what came of it.
    func result(of c: BlockView.Call) async throws -> JSON {
        try await withCheckedThrowingContinuation { (done: CheckedContinuation<JSON, any Error>) in
            ask(.init(.call, id: id.uuidString, method: c.method, args: c.args)) { [weak self] r in
                switch r {
                case .success(let reply) where reply.ok: done.resume(returning: reply.result ?? .null); self?.refresh()
                case .success(let reply): done.resume(throwing: CxSocket.Failure(reply.error ?? "It gave no answer"))
                case .failure(let e): done.resume(throwing: e)
                }
            }
        }
    }

    func open(_ row: BlockView.Row) {
        if let c = row.call { return call(c) }
        if let pane = row.pane { return go(to: pane) }
        guard let file = row.file, file.hasPrefix("/") else { return }
        // One of another machine is copied here and shown, never opened: what
        // it is, only that machine has said.
        guard host == nil else { return FarFiles.open(file, from: host) { [weak self] in self?.problem = "\($0). \($1)" } }
        if !NSWorkspace.shared.open(URL(fileURLWithPath: file)) { Sounds.play(.error) }
    }

    /// Brings the pane to the front, with its session if no window has it open.
    private func go(to pane: String) {
        func focus(_ session: String?) {
            var r = Cx.Request(op: .focus, id: pane)
            r.host = host; r.sessionID = session
            CxServer.send(r) { [weak self] said in
                switch said {
                case .success(let reply): if !reply.ok { Sounds.play(.error); self?.problem = reply.error }
                case .failure(let e): Sounds.play(.error); self?.problem = "\(e)"
                }
            }
        }
        guard let host else { return focus(nil) }
        // Only the machine that keeps it knows its session.
        RemoteHosts.shared.send(.init(op: .sessions), to: host) { [weak self] said in
            guard case .success(let r) = said, let s = r.sessions?.first(where: { $0.panes.contains(pane) }) else {
                Sounds.play(.error)
                self?.problem = "That pane is not there any more"
                return
            }
            focus(s.id)
        }
    }

    private func ask(_ q: BlockRequest, then: @escaping @MainActor (Result<Cx.Reply, any Error>) -> Void) {
        Self.ask(q, on: host, then: then)
    }
    static func ask(_ q: BlockRequest, on host: String?, then: @escaping @MainActor (Result<Cx.Reply, any Error>) -> Void) {
        var r = Cx.Request(op: .block)
        r.block = q
        if let host { RemoteHosts.shared.send(r, to: host, then: then) } else { CxServer.send(r, then: then) }
    }

    // MARK: Types

    /// The types each machine has besides the terminal, as last heard.
    private(set) static var types: [String?: [String]] = [:]
    static func learnTypes(of host: String?) {
        ask(.init(.types), on: host) { r in
            if case .success(let reply) = r, reply.ok { types[host] = (reply.types ?? []).map(\.type).filter { $0 != Pane.terminal } }
        }
    }
}

extension BlockModel {
    static func name(of type: String) -> String { type.prefix(1).uppercased() + type.dropFirst() }

    /// Those on this Mac that can be opened with nothing said about them.
    static func typesToOpen() async -> [String] {
        func reply(_ q: BlockRequest) async -> Cx.Reply? {
            await withCheckedContinuation { c in ask(q, on: nil) { c.resume(returning: try? $0.get()) } }
        }
        var out: [String] = []
        for t in await reply(.init(.types))?.types ?? [] where t.type != Pane.terminal {
            guard let c = await reply(.init(.inspect, type: t.type))?.contract, c.canBeANewTab else { continue }
            out.append(t.type)
        }
        return out
    }
}

extension BlockContract {
    var canBeANewTab: Bool { (isVisible || isAttachable) && !takes.contains { $0.required == true } }
}

extension AppState {
    /// What ⌘T and the plus open: a terminal, or the block that was chosen in
    /// Settings. A tab is always there afterwards.
    func newTab() {
        if let home { home.comeForward(); return home.newTab() }
        guard prefs.newTab != Pane.terminal else { addTab(); return }
        let type = prefs.newTab, pane = selectedTab?.paneTree.activePane
        let inherits = Ghostty.App.shared?.inheritWorkingDirectory.applies(to: .tab) ?? true
        let folder = !inherits ? nil : pane.flatMap { host(of: $0) == host && (host != nil || !$0.cwdIsRemote) ? $0.cwd : nil }
        BlockModel.ask(.init(.open, type: type, folder: folder, session: sessionID.uuidString), on: host) { [weak self] r in
            guard let self else { return }
            var why = "\(BlockModel.name(of: type)) can't be opened"
            switch r {
            case .success(let reply) where reply.ok:
                if let id = reply.block.flatMap(UUID.init(uuidString:)) { return self.pane(id: id) != nil ? goTo(id) : { awaited = id }() }
            case .success(let reply): why = reply.error ?? why
            case .failure(let e): why = "\(e)"
            }
            addTab().paneTree.activePane?.clip = .init(note: why, symbol: "exclamationmark.triangle", failed: true)
        }
    }

    /// Without bringing the app forward: a script may have asked for it.
    func goTo(_ id: UUID) {
        guard let tab = tabs.first(where: { $0.paneTree.root.findLeaf(of: id) != nil }), let pane = pane(id: id) else { return }
        // First, as the keyboard goes to the pane that is active when asked.
        tab.paneTree.focus(pane)
        if isAway(tab) { shower(of: tab).focusActiveSurface() } else { select(tab.id) }
    }

    /// Opens a block beside the active pane, on its machine and in its folder,
    /// and goes to it.
    func openBlock(_ type: String) {
        guard let pane = selectedTab?.paneTree.activePane else { return Sounds.play(.error) }
        let host = host(of: pane), keeper = keeper
        // In an ssh session the folder is one of a machine the server isn't on.
        let folder = host != nil || !pane.cwdIsRemote ? pane.cwd : nil
        BlockModel.ask(.init(.open, type: type, folder: folder, beside: pane.host == nil ? pane.id.uuidString : nil), on: host) { [weak keeper] r in
            guard let keeper else { return }
            switch r {
            case .success(let reply) where reply.ok:
                guard let id = reply.block.flatMap(UUID.init(uuidString:)) else { return }
                // That machine has no place for it: the session is kept elsewhere.
                if let there = pane.host { keeper.adopt(.init(pane: id.uuidString, beside: pane.id.uuidString, axis: .horizontal, cwd: folder,
                                                          type: reply.contract?.isAttachable == true ? nil : type, host: there,
                                                          streams: reply.contract?.programStreams)) }
                if keeper.pane(id: id) != nil { keeper.goTo(id) } else { keeper.awaited = id }
            case .success(let reply): pane.clip = .init(note: reply.error ?? "It can't be opened", symbol: "exclamationmark.triangle", failed: true)
            case .failure(let e): pane.clip = .init(note: "\(e)", symbol: "exclamationmark.triangle", failed: true)
            }
        }
    }
}
