import AppKit
import Combine
import CxCore
import SwiftUI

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
    @Published var selection: Set<String> = [] { didSet { if selection != oldValue { look(); tell() } } }
    var selectedRows: [BlockView.Row] { selection.isEmpty ? [] : rows.filter { selection.contains($0.id) } }
    /// The one that is, if it is only one.
    var selected: BlockView.Row? { selection.count == 1 ? rows.first { $0.id == selection.first } : nil }
    /// An action that wants something typed before it is done. `row`: the one
    /// it is about, which is typed over.
    struct Asking: Equatable { var action: BlockView.Action, row: String? }
    @Published var asking: Asking?
    /// An action that waits for a yes.
    @Published var confirming: Asking?
    /// What there is to see of what is selected, beside the list. `row` is nil
    /// when it is not one row that has something to show.
    @Published private(set) var closer: Closer? { didSet { read() } }
    /// Where one is in the changes that it shows.
    let reader = ChangesReader()
    struct Closer: Equatable { let row: String?; let view: BlockView }
    private var looking: Task<Void, Never>?
    /// What the block has as selected, as far as is known here, for one that
    /// wants to know.
    private var chosen: [String]?
    private var telling: Task<Void, Never>?
    var isTelling: Bool { telling != nil }
    /// How often it was told, and how many of these it hasn't answered yet. What
    /// its state was before the last of them is no news.
    private var told = 0, unanswered = 0
    /// The selection follows the block, or its rows; nobody has chosen.
    private var isFollowing = false
    /// What is written in the field below the list and not sent yet, and there
    /// too what an action asks for.
    @Published private var draft = ""
    @Published private var reply = ""
    var asksBelow: Bool { view?.field != nil }
    var written: String {
        get { asking == nil ? draft : reply }
        set { if asking == nil { draft = newValue } else { reply = newValue } }
    }
    /// The keyboard is wanted in the list, or in the field below it.
    var onTurn: ((_ toList: Bool) -> Void)?
    /// The place is typed over, while it is not nil.
    @Published var going: String? { didSet { offerAt = nil } }
    /// The one of the places to choose from that the keys are at.
    @Published var offerAt: Int?
    /// Whether it is wanted, in every block of its type.
    @Published var looksCloser: Bool {
        didSet {
            if !isUsual { InstanceState.defaults.set(!looksCloser, forKey: Self.withoutPreview(type)) }
            if !looksCloser { fills = false }
            look()
        }
    }
    /// The closer look has the whole pane: the file it shows was opened.
    @Published var fills = false
    /// It is set to what the block has it, as nobody has chosen.
    private var isUsual = false
    private static func withoutPreview(_ type: String) -> String { "conterm.blocks.withoutPreview" + (type == "files" ? "" : "." + type) }
    /// How many files are on their way here from another machine.
    @Published private(set) var arriving = 0
    /// To select once it is in the list.
    private var next: String?
    /// A call has given a pane, to go there.
    var onPane: ((UUID) -> Void)?
    /// Counts the times the keyboard was given to it.
    @Published private(set) var focused = 0
    /// Its folder has changed: where a pane split off it begins.
    var onFolder: ((String) -> Void)?
    var onView: ((BlockView) -> Void)?

    typealias Answer = @MainActor (Result<Cx.Reply, any Error>) -> Void
    /// How its machine is asked.
    var send: (BlockRequest, @escaping Answer) -> Void {
        // Who puts another in its place means all that is asked.
        didSet { sendAside = nil; sendTogether = nil }
    }
    /// On another machine, a look at a row doesn't wait for what the list is
    /// asked, and what it is asked together goes there on one trip.
    private var sendAside: ((BlockRequest, @escaping Answer) -> Void)?
    private var sendTogether: (([BlockRequest], @escaping @MainActor (Result<[Cx.Reply], any Error>) -> Void) -> Void)?
    private var isAsking = false, again = false
    private var contract: BlockContract?
    private static let all = NSHashTable<BlockModel>.weakObjects()

    init(id: UUID, type: String, host: String?) {
        self.id = id; self.type = type; self.host = host
        looksCloser = !InstanceState.defaults.bool(forKey: Self.withoutPreview(type))
        let lane = id.uuidString
        send = { Self.ask($0, on: host, lane: lane, then: $1) }
        if let host {
            sendAside = { Self.ask($0, on: host, lane: lane + Self.aside, then: $1) }
            sendTogether = { all, then in
                let requests = all.map { q in
                    var r = Cx.Request(op: .block)
                    r.block = q
                    return r
                }
                RemoteHosts.shared.ask(host, lane: lane, { try CxSocket.calls($0, requests, timeoutMS: 15_000) }, then: then)
            }
        }
        reader.send = { [weak self] c in
            do { _ = try await self?.result(of: c); return true } catch { Sounds.play(.error); self?.problem = "\(error)"; return false }
        }
        Self.all.add(self)
    }

    private nonisolated static let aside = " aside"
    isolated deinit {
        if let host { for l in ["", Self.aside] { RemoteHosts.shared.leave(id.uuidString + l, on: host) } }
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
        // The app counts changes too, where agents are listed.
        if type == "review", host == nil, e.name == "reviewed", let root = e.data?["folder"]?.text { WorktreeWatch.shared.acknowledge(root: root) }
        if e.name == "closed", let page { page.close(); WebPage.forget(id, on: host) }
        guard e.name == "changed" else { return }
        if let folder = e.data?["state"]?["folder"]?.text { onFolder?(folder) }
        refresh()
    }

    /// Many changes in a row are one question, and one more after its answer.
    func refresh() {
        guard !isAsking else { again = true; return }
        isAsking = true
        let before = unanswered == 0 ? told : -1
        let inspect = BlockRequest(.inspect, id: id.uuidString), look = BlockRequest(.call, id: id.uuidString, method: BlockView.method.name)
        if let sendTogether {
            return sendTogether([inspect, look]) { [weak self] r in
                guard let self else { return }
                switch r {
                case .failure(let e): settle(.failure(e))
                case .success(let said): hear(.success(said[0])).map { self.settle(.success(said[1]), $0, before) }
                }
            }
        }
        ask(inspect) { [weak self] r in
            guard let self, let contract = hear(r) else { return }
            ask(look) { [weak self] r in self?.settle(r, contract, before) }
        }
    }
    /// What the block is, or nil and the end of it.
    private func hear(_ r: Result<Cx.Reply, any Error>) -> BlockContract? {
        guard case .success(let info) = r, info.ok else { settle(r); return nil }
        if let now = info.blocks?.first?.state, now != state { state = now }
        if let folder = state["folder"]?.text { onFolder?(folder) }
        if let c = info.contract, c.isVisible { return c }
        settle(.failure(CxSocket.Failure("\(type) has nothing to show")))
        return nil
    }

    private func settle(_ r: Result<Cx.Reply, any Error>, _ contract: BlockContract? = nil, _ before: Int = 0) {
        switch r {
        case .success(let reply) where reply.ok:
            do {
                guard let contract, let v = reply.result else { break }
                let new = try BlockView(v, of: contract)
                self.contract = contract
                show(new)
                if let choose = new.choose, before == told { follow((state[choose.at]?.items ?? []).compactMap(\.text)) }
                problem = nil
                if !again { next = nil }
            } catch { problem = "\(error)" }
        case .success(let reply):
            problem = reply.error ?? "It gave no answer"
            ended = reply.error?.hasPrefix("no such block") == true
        case .failure(let e): problem = "\(e)"
        }
        isAsking = false
        if again { again = false; refresh() }
    }

    // MARK: A page that is browsed

    /// Its page, which goes on while the pane isn't drawn.
    @Published private(set) var page: WebPage?
    private var pageWatch: Set<AnyCancellable> = []
    /// The keyboard is wanted in the page.
    var onPage: (() -> Void)?
    func toPage() { onPage?() }
    /// The page, while that is what the pane shows.
    var browsed: WebPage? { view?.parts?.count == 1 && view?.parts?.first?.browses == true && !ended ? page : nil }
    /// To the page before, or to where one is chosen.
    func pageBack() { if let page, page.canGoBack { page.back() } else if let back = view?.back { page?.remember(); call(back) } }

    private func browse(_ part: BlockView.Part) {
        let page = page ?? WebPage(block: id, host: host)
        if self.page == nil {
            page.surround(isDark: isDark)
            page.onSay = { [weak self] what, isGood in isGood ? self?.tell(what) : self?.say(what) }
            page.$ground.combineLatest(page.$failure, page.$width, page.$sides).map { c, failure, width, sides in failure == nil && width == nil && sides == nil ? c : nil }
                .removeDuplicates().sink { [weak self] in self?.ground = $0 }.store(in: &pageWatch)
            self.page = page
        }
        page.onPlace = part.call.flatMap { c in part.into.map { into in { [weak self] now in
            guard let self else { return }
            ask(.init(.call, id: id.uuidString, method: c.method, args: c.filled(into, now))) { _ in }
        } } }
        page.pointer.onPoint = part.point.flatMap { c in part.at.map { at in { [weak self] what in
            _ = try await self?.result(of: .init(c.method, c.filled(at, what)))
        } } }
        page.show(part)
    }

    /// The block asks something of its page. Whoever has none says nothing, and
    /// leaves it to an app that does.
    func asked(_ what: String) {
        Task {
            // It may be asked before its view has come here.
            refresh()
            for _ in 0..<60 where page == nil { try? await Task.sleep(for: .seconds(0.05)) }
            guard let page else { return }
            var take = BlockRequest(.take, id: id.uuidString)
            take.ask = what
            guard let got = await reply(to: take), got.ok, let name = got.result?["what"]?.text else { return }
            var answer = BlockRequest(.answer, id: id.uuidString)
            answer.ask = what
            do { answer.args = try await page.perform(name, got.result?["args"] ?? .null) } catch { answer.error = String("\(error)".prefix(50_000)).withoutControls }
            _ = await reply(to: answer)
        }
    }
    /// Aside: what the view is asked goes on meanwhile.
    private func reply(to q: BlockRequest) async -> Cx.Reply? {
        await withCheckedContinuation { c in (sendAside ?? send)(q) { c.resume(returning: try? $0.get()) } }
    }

    /// Takes a view as the one that is shown now.
    func show(_ new: BlockView) {
        if let part = new.parts?.first(where: { $0.browses == true && $0.kind == BlockView.Kind.page.rawValue }) { browse(part) }
        isFollowing = true
        defer { isFollowing = false }
        if view != nil, view?.whereabouts != new.whereabouts {
            filter = nil; selection = []; asking = nil; looks = [:]
            // Names of the place before, which can be there again.
            telling?.cancel(); telling = nil; chosen = nil
        }
        let old = view?.rows ?? []
        if view != new { view = new; if closer == nil { read() } }
        if looksCloser != (new.aside != false), InstanceState.defaults.object(forKey: Self.withoutPreview(type)) == nil {
            isUsual = true
            looksCloser = new.aside != false
            isUsual = false
        }
        onView?(new)
        let there = Set((new.rows ?? []).map(\.id))
        if let row = next, there.contains(row) { next = nil; selection = [row] }
        else if selection.isSubset(of: there) { look(after: 0) }
        // The next one, when all that was selected is gone: so one goes
        // through a folder, and puts this and that into the Trash.
        else if selection.isDisjoint(with: there), let at = old.firstIndex(where: { selection.contains($0.id) }) {
            let now = old[at...].first { there.contains($0.id) } ?? old[..<at].last { there.contains($0.id) }
            selection = now.map { [$0.id] } ?? []
        } else { selection.formIntersection(there) }
    }

    // MARK: What is selected

    /// Takes over what the block says is selected, unless that is only what it
    /// was told from here.
    private func follow(_ said: [String]) {
        let isNews = said != chosen
        chosen = said
        // What is about to be told goes first, and isn't put off: a block that
        // changes all the time would never hear of it.
        guard telling == nil else { return }
        guard isNews else { return tell() }
        isFollowing = true
        defer { isFollowing = false }
        let new = Set(said).intersection((view?.rows ?? []).map(\.id))
        // It can't be seen among those that the filter leaves.
        if !new.isEmpty, !new.isSubset(of: Set(rows.map(\.id))) { filter = nil }
        if new != selection { selection = new }
    }

    /// Tells a block that wants to know what is selected, once that has settled.
    private func tell() {
        guard !isFollowing, let choose = view?.choose else { return }
        telling?.cancel()
        telling = nil
        guard Set(chosen ?? []) != selection else { return }
        telling = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.12))
            guard !Task.isCancelled, let self else { return }
            telling = nil
            let all = (view?.rows ?? []).map(\.id).filter(selection.contains)
            guard Set(chosen ?? []) != Set(all) else { return }
            chosen = all
            told += 1
            unanswered += 1
            // One that is gone meanwhile is no longer in the next view either.
            ask(.init(.call, id: id.uuidString, method: choose.call.method, args: choose.call.filled(choose.into, .list(all.map { .text($0) })))) { [weak self] _ in
                guard let self else { return }
                unanswered -= 1
                // What was left out meanwhile.
                if unanswered == 0 { refresh() }
            }
        }
    }

    // MARK: A closer look

    /// What was shown of rows, to be there at once for who comes back to one.
    private var looks: [String: BlockView] = [:]
    /// Asks for what is shown of the selected row. The first time not at once:
    /// the click may be the first of two, which open it.
    private func look(after wait: Double? = nil) {
        looking?.cancel()
        let chosen = selectedRows
        guard looksCloser || fills, !chosen.isEmpty else { if closer != nil { closer = nil }; fills = false; return }
        guard chosen.count == 1, let row = chosen.first, row.view == true else {
            fills = false
            // Once there it stays, or the list would jump at every folder.
            if closer != nil { closer = .init(row: nil, view: Self.summary(of: chosen)) }
            return
        }
        let wait = wait ?? (closer == nil ? 0.22 : 0.05)
        if closer != nil, closer?.row != row.id, let known = looks[row.id] { closer = .init(row: row.id, view: known) }
        looking = Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard !Task.isCancelled, let self else { return }
            let r = await closeLook(at: row)
            guard !Task.isCancelled else { return }
            let new: BlockView
            do { new = try r.get() } catch { new = BlockView(title: row.title, note: "\(error)") }
            if closer != .init(row: row.id, view: new) { closer = .init(row: row.id, view: new) }
            // From far away the next one is on its way before anybody gets there.
            guard host != nil, let i = rows.firstIndex(where: { $0.id == row.id }), i + 1 < rows.count, rows[i + 1].view == true, looks[rows[i + 1].id] == nil else { return }
            _ = await closeLook(at: rows[i + 1])
        }
    }
    private func closeLook(at row: BlockView.Row) async -> Result<BlockView, any Error> {
        guard let contract else { return .failure(CxSocket.Failure("It gave no answer")) }
        let q = BlockRequest(.call, id: id.uuidString, method: BlockView.method.name, args: .object(["of": .text(row.id)])), place = view?.whereabouts
        let r: Result<Cx.Reply, any Error> = await withCheckedContinuation { done in (sendAside ?? send)(q) { done.resume(returning: $0) } }
        let new = Result {
            let said = try r.get()
            guard said.ok else { throw CxSocket.Failure(said.error ?? "It gave no answer") }
            return try BlockView(said.result ?? .null, of: contract)
        }
        // A row over there can have the same name.
        guard view?.whereabouts == place else { return new }
        // Some hold a whole file.
        if looks.count >= 50 { looks = [:] }
        looks[row.id] = try? new.get()
        return new
    }
    /// Whether the keyboard can go from the list into changes beside it.
    var showsChanges: Bool { closer.map { $0.row != nil && $0.row == selected?.id && $0.view.changes != nil } ?? false }
    /// To the next change, and after the last one of a row to those of the next.
    func toChange(forward: Bool) -> Bool {
        if reader.toChange(forward: forward) { return true }
        guard let i = rows.firstIndex(where: { $0.id == selected?.id }) else { return false }
        let others = forward ? Array(rows[(i + 1)...]) : rows[..<i].reversed()
        guard let next = others.first(where: { $0.view == true }) else { return false }
        reader.comesFromBelow = !forward
        selection = [next.id]
        return true
    }
    private func read() { reader.take(closer?.view.changes ?? (closer == nil ? view?.changes : nil), of: closer?.row) }
    private static func summary(of rows: [BlockView.Row]) -> BlockView {
        var v = BlockView(title: rows.count == 1 ? rows[0].title : "\(rows.count) selected")
        v.icon = rows.count == 1 ? rows[0].icon : nil
        v.detail = rows.count == 1 ? rows[0].detail : nil
        return v
    }
    // MARK: What is done with it

    /// `then` hears whether it was done.
    func call(_ c: BlockView.Call, then: ((Bool) -> Void)? = nil) {
        ask(.init(.call, id: id.uuidString, method: c.method, args: c.args)) { [weak self] r in
            guard let self else { return }
            defer { if case .success(let reply) = r { then?(reply.ok) } else { then?(false) } }
            switch r {
            case .success(let reply) where !reply.ok: Sounds.play(.error); problem = reply.error
            case .failure(let e): Sounds.play(.error); problem = "\(e)"
            // A call that changes nothing tells of no change.
            case .success(let reply):
                if let row = reply.result?["row"]?.text { next = row }
                if let text = reply.result?["copy"]?.text, !text.isEmpty {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                    Sounds.play(.copy)
                }
                refresh()
                if let pane = reply.result?["pane"]?.text.flatMap(UUID.init(uuidString:)) { onPane?(pane) }
            }
        }
    }

    /// Does an action, or first asks for what it needs.
    func perform(_ a: BlockView.Action, on row: String? = nil) {
        if a.confirm != nil { confirming = .init(action: a, row: row) } else { go(on: .init(action: a, row: row)) }
    }
    /// Once there is nothing to confirm, or it is.
    func go(on a: Asking) {
        guard let into = a.action.into else { return call(a.action.call) }
        if asksBelow { reply = a.action.call.args?[into]?.text ?? "" }
        // A name is typed in the row, which an opened file has taken the place of.
        // The list is back at once: a field keeps the width it began with.
        else if a.row != nil, fills {
            var still = Transaction()
            still.disablesAnimations = true
            withTransaction(still) { shrink() }
        }
        asking = a
        if asksBelow { onTurn?(false) }
    }
    /// Sends what is written below the list. It is there again if it was refused:
    /// nobody writes the same twice gladly.
    func finishWriting() {
        let text = written.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if let asked = asking {
            let was = reply
            answer(text) { [weak self] isDone in
                guard !isDone, let self, asking == nil else { return }
                reply = was
                asking = asked
            }
            return onTurn?(true) ?? ()
        }
        guard let f = view?.field else { return }
        let was = draft
        draft = ""
        call(.init(f.call.method, f.call.filled(f.into, text))) { [weak self] isDone in if !isDone, let self, draft.isEmpty { draft = was } }
    }
    /// What was asked isn't answered after all.
    func leaveWriting() {
        asking = nil
        onTurn?(true)
    }
    func answer(_ text: String, then: ((Bool) -> Void)? = nil) {
        guard let asked = asking, let into = asked.action.into else { return }
        asking = nil
        let was = asked.action.call.args?[into]?.text
        // With the name of a row left as it is, nothing is wanted.
        guard asked.row == nil || text != was else { return }
        call(.init(asked.action.call.method, asked.action.call.filled(into, text)), then: then)
    }

    /// The first with this shortcut: of the selected rows, or of all.
    func action(for chords: [KeyChord]) -> (action: BlockView.Action, row: String?)? {
        func has(_ a: BlockView.Action) -> Bool { a.key.flatMap { try? KeyChord(parsing: $0) }.map(chords.contains) == true }
        let rows = selectedRows
        if let a = BlockView.Action.common(to: rows).first(where: has) { return (a, rows.count == 1 ? rows[0].id : nil) }
        return view?.actions?.first(where: has).map { ($0, nil) }
    }

    /// Takes files that were dropped or pasted. Those of another machine are
    /// copied to a place of their own on the block's first, so that it has to
    /// do with whole ones only.
    func take(_ cargo: Cargo, into drop: BlockView.Drop, moving: Bool) {
        guard cargo.host != host else { return call(drop.filled(cargo.paths, moving: moving)) }
        let n = cargo.paths.count
        arriving += n
        FarFiles.carry(cargo, to: host) { [weak self] r in
            guard let self else { return }
            arriving -= n
            switch r {
            case .success(let there): call(drop.filled(there, moving: true))
            case .failure(let e): if e.description != FarFiles.stopped { Sounds.play(.error); problem = e.description }
            }
        }
    }

    func say(_ why: String) { problem = why }
    /// What has gone well, for a moment.
    @Published private(set) var news: String?
    func tell(_ what: String) {
        news = what
        Task { try? await Task.sleep(for: .seconds(4)); if news == what { news = nil } }
    }
    /// Whether the theme around a page is a dark one, which the page is told.
    var isDark = true { didSet { page?.surround(isDark: isDark) } }
    /// The colour of the page at its top, which goes on above it.
    @Published private(set) var ground: NSColor?

    // MARK: What there is to choose from while it is typed

    /// Those that have in them what was typed; all of them before anything is. What
    /// can be no address is something to look for.
    var offers: [BlockView.Offer] {
        guard let going, let place = view?.place, let all = place.offers else { return [] }
        let typed = going.trimmingCharacters(in: .whitespaces)
        if typed.isEmpty || typed == place.typed || typed == browsed?.address { return Array(all.filter { !Self.same($0.typed, browsed?.address ?? place.typed ?? "") }.prefix(8)) }
        let found = all.filter { o in [o.title, o.detail ?? "", o.typed].contains { $0.localizedCaseInsensitiveContains(typed) } }.prefix(7)
        return found + [Self.search(typed)].compactMap { $0 }
    }
    private static func same(_ a: String, _ b: String) -> Bool { a == b || a + "/" == b || a == b + "/" }
    static func search(_ typed: String) -> BlockView.Offer? {
        let isPlace = typed.hasPrefix("/") || typed.hasPrefix("~") || typed.hasPrefix(".") || typed.contains("://") || !typed.contains(" ") && typed.contains { ".:/".contains($0) } || typed.allSatisfy(\.isNumber)
        guard !isPlace, typed.count < 500 else { return nil }
        var c = URLComponents(string: "https://duckduckgo.com/")!
        c.queryItems = [.init(name: "q", value: typed)]
        // A plus would be read as a space.
        c.percentEncodedQuery = c.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return .init(title: "Search the Web for “\(typed)”", detail: "DuckDuckGo", icon: "search", typed: c.string ?? "")
    }
    func stepOffer(_ by: Int) {
        let n = offers.count
        guard n > 0 else { return }
        offerAt = offerAt.map { ($0 + by + n) % n } ?? (by > 0 ? 0 : n - 1)
    }
    func take(_ o: BlockView.Offer) { offerAt = nil; go(toTyped: o.typed); toPage() }
    /// To the one that was chosen with the keys, or that can only be searched for.
    func goToOffer() -> Void? {
        if let i = offerAt, offers.indices.contains(i) { return take(offers[i]) }
        if let typed = going?.trimmingCharacters(in: .whitespaces), typed.contains(" "), let o = Self.search(typed) { return take(o) }
        return nil
    }
    /// Begins to point at parts of the page, or ends it.
    func point() {
        guard let page = browsed else { return }
        // Only one page can be pointed at.
        page.showSides(false)
        page.pointer.turn(!page.pointer.isOn)
    }
    /// Lays the page out for another screen, or as large as the pane.
    func lay(out s: PageScreen?, _ look: String?) {
        guard let c = view?.parts?.first?.screen else { return }
        var args: [String: JSON] = [:]
        if let s { args["width"] = .integer(s.width); if let h = s.height { args["height"] = .integer(h) } }
        if let look { args["look"] = .text(look) }
        call(.init(c.method, c.filled(args)))
    }

    /// Goes to the place that was typed.
    func go(toTyped typed: String) {
        going = nil
        guard let place = view?.place, let c = place.call, let into = place.into, typed != place.typed,
              case let text = typed.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return }
        call(.init(c.method, c.filled(into, .text(text))))
    }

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

    /// Return, or two clicks.
    func press(_ row: BlockView.Row) { if let a = row.first { perform(a, on: row.id) } else { open(row) } }
    func open(_ row: BlockView.Row) {
        if let c = row.call ?? row.instead { return call(c) }
        if let pane = row.pane { return go(to: pane) }
        // Here, and not in an app that nobody has asked for.
        guard row.view == true else { return openFile(of: row) }
        if selection != [row.id] { selection = [row.id] }
        fills = true
        look(after: 0)
    }
    /// Back to the list.
    func shrink() {
        fills = false
        look(after: 0)
    }
    /// In the app the Mac has for it.
    func openFile(of row: BlockView.Row) {
        guard let file = row.file, file.hasPrefix("/") else { return }
        // One of another machine is copied here and shown, never opened: what
        // it is, only that machine has said.
        guard host == nil else { return FarFiles.open(file, from: host) { [weak self] in self?.problem = "\($0). \($1)" } }
        if !UsualApp.open(URL(fileURLWithPath: file)) { Sounds.play(.error) }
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

    private func ask(_ q: BlockRequest, then: @escaping Answer) { send(q, then) }
    static func ask(_ q: BlockRequest, on host: String?, now: Bool = false, lane: String? = nil, then: @escaping Answer) {
        var r = Cx.Request(op: .block)
        r.block = q
        if let host { RemoteHosts.shared.send(r, to: host, now: now, lane: lane, then: then) } else { CxServer.send(r, then: then) }
    }

    /// The same for somebody who waits, but not longer than this many seconds.
    static func reply(to q: BlockRequest, on host: String?, within limit: Double) async -> Cx.Reply? {
        await withCheckedContinuation { c in
            var waiting: CheckedContinuation<Cx.Reply?, Never>? = c
            func answer(_ r: Cx.Reply?) { waiting?.resume(returning: r); waiting = nil }
            ask(q, on: host, now: true) { answer(try? $0.get()) }
            DispatchQueue.main.asyncAfter(deadline: .now() + limit) { answer(nil) }
        }
    }

    // MARK: Types

    /// The types each machine has besides the terminal, as last heard.
    private(set) static var types: [String?: [String]] = [:]
    /// Those that can have something in them that isn't saved.
    static var canLose: Set<String> = ["nvim"]
    static func learnTypes(of host: String?) {
        ask(.init(.types), on: host) { r in
            if case .success(let reply) = r, reply.ok { types[host] = (reply.types ?? []).map(\.type).filter { $0 != Pane.terminal } }
        }
    }
}

extension BlockModel {
    /// What the types that come with the app are called, before one is open to
    /// say so itself. `isAsked`: it can't be opened without being told what of.
    private static let looks: [String: (title: String, symbol: String, isAsked: Bool)] = [
        "files": ("Files", "folder", false), "nvim": ("Neovim", "doc.text", false), "agents": ("Agents", "person", false),
        "review": ("Review", "plusminus", false), "todo": ("To Do", "checklist", false), "checks": ("Checks", "checkmark.seal", false), "browser": ("Browser", "globe", false), "preview": ("Browser", "globe", false), "log": ("Log", "doc.plaintext", true),
    ]
    static func name(of type: String) -> String { looks[type]?.title ?? type.prefix(1).uppercased() + type.dropFirst() }
    static func symbol(of type: String) -> String { looks[type]?.symbol ?? "square.dashed" }
    /// Those of a machine to choose from, the ones used most first.
    static func choices(on host: String?) -> [String] {
        let all = types[host] ?? [], first = ["files", "nvim", "browser", "review", "todo", "checks"].filter(all.contains)
        return first + all.filter { !first.contains($0) && looks[$0]?.isAsked != true }
    }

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
    func newTab(_ type: String? = nil, _ args: [String: JSON] = [:]) {
        if let home { home.comeForward(); return home.newTab(type, args) }
        let type = type ?? prefs.newTab
        guard type != Pane.terminal else { addTab(); return }
        let pane = selectedTab?.paneTree.activePane
        let inherits = Ghostty.App.shared?.inheritWorkingDirectory.applies(to: .tab) ?? true
        let folder = !inherits ? nil : pane.flatMap { host(of: $0) == host && (host != nil || !$0.cwdIsRemote) ? $0.cwd : nil }
        BlockModel.ask(.init(.open, type: type, args: args.isEmpty ? nil : .object(args), folder: folder, session: sessionID.uuidString), on: host) { [weak self] r in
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

    /// Goes to a pane that a block has just opened, or found.
    func follow(_ id: UUID, from pane: Pane) {
        let keeper = keeper
        guard keeper.pane(id: id) == nil else { return keeper.goTo(id) }
        // Told of any moment, unless its machine has no place for it.
        guard let there = pane.host else { return keeper.awaited = id }
        BlockModel.ask(.init(.inspect, id: id.uuidString), on: there) { [weak keeper] r in
            guard let keeper, case .success(let reply) = r, reply.ok, let b = reply.blocks?.first else { return }
            keeper.adopt(.init(pane: id.uuidString, beside: pane.id.uuidString, axis: .horizontal, cwd: b.state["folder"]?.text ?? pane.cwd,
                               type: reply.contract?.isAttachable == true ? nil : b.type, host: there, streams: reply.contract?.programStreams))
            keeper.goTo(id)
        }
    }

    /// The type of block that a pane has, also of one with a terminal.
    func type(of pane: Pane) -> String? {
        pane.type ?? DetachedSessions.shared.pane(pane.id.uuidString, on: host(of: pane))?.type
            ?? (pane.streams.contains(EditorLink.stream) ? "nvim" : nil)
    }

    /// The key for a type of block: goes to the one in this tab, or opens one
    /// beside the active pane; pressed in it, goes back to where one was. What
    /// is chosen in one of the two, files or editor, is shown in the other.
    func toggleBlock(_ type: String) {
        guard let tree = selectedTab?.paneTree, let pane = tree.activePane else { return Sounds.play(.error) }
        let mine = self.type(of: pane)
        guard mine != type else {
            // The one before may be closed by now.
            let all = tree.root.leaves()
            guard let back = all.first(where: { $0.id == tree.before && $0 !== pane }) ?? all.first(where: { self.type(of: $0) != type }) else { return Sounds.play(.error) }
            return goTo(back.id)
        }
        if type == "nvim", mine == "files", let file = pane.block?.selected?.file { return showBlock(type, ["file": .text(file)]) }
        guard type == "files", mine == "nvim" else { return showBlock(type) }
        BlockModel.ask(.init(.inspect, id: pane.id.uuidString), on: host(of: pane)) { [weak self] r in
            let state = (try? r.get())?.blocks?.first?.state
            guard let file = state?["file"]?.text, file.hasPrefix("/") else { self?.showBlock(type); return }
            // One that was never written is in no list.
            self?.showBlock(type, ["path": .text(state?["new"]?.flag == true ? (file as NSString).deletingLastPathComponent : file)])
        }
    }

    /// Shows what was changed in a repository of this Mac: beside its agent, or
    /// else beside any terminal that is in it.
    func review(_ root: String, by agent: Pane? = nil) {
        let windows = (NSApp.delegate as? AppDelegate)?.windows.map(\.state) ?? []
        func isInIt(_ p: Pane, _ s: AppState) -> Bool {
            s.host(of: p) == nil && !p.cwdIsRemote && p.cwd.map { $0 == root || $0.hasPrefix(root + "/") } == true
        }
        let all = windows.flatMap { s in s.tabs.flatMap { t in t.paneTree.root.leaves().map { (state: s, tab: t, pane: $0) } } }
        guard let there = all.first(where: { $0.pane === agent }) ?? all.first(where: { isInIt($0.pane, $0.state) && $0.pane.agent.phase != .idle })
            ?? all.first(where: { isInIt($0.pane, $0.state) }) else { return newTab("review", ["path": .text(root)]) }
        there.state.reveal(there.tab, there.pane)
        var args: [String: JSON] = ["path": .text(root)]
        if let agent { args["agent"] = .text(agent.id.uuidString) }
        there.state.shower(of: there.tab).showBlock("review", args)
    }

    /// Puts something on the list of the active pane's folder, which doesn't have
    /// to be open for that.
    func addToDo(_ text: String) {
        guard let pane = selectedTab?.paneTree.activePane else { return Sounds.play(.error) }
        whereabouts(of: pane) { [weak self] at in
            guard let self else { return }
            let host: String?, folder: String?
            switch at {
            case .own: (host, folder) = (self.host(of: pane), self.host(of: pane) != nil || !pane.cwdIsRemote ? pane.cwd : nil)
            case .reached(let a, let f): (host, folder) = (a, f)
            case .outOfReach(let why): pane.clip = .init(note: why, symbol: "network.slash", failed: true); return
            }
            BlockModel.ask(.init(.call, type: "todo", method: "add", args: .object(["text": .text(text)]), folder: folder ?? "~"), on: host) { r in
                let why: String? = switch r {
                case .success(let reply) where reply.ok: nil
                case .success(let reply): host != nil && (Self.isTooOld(reply.error) || reply.error?.hasPrefix("no such block") == true) ? "Conterm X there is older and has no To Do" : reply.error ?? "It wasn't added"
                case .failure(let e): "\(e)"
                }
                pane.clip = .init(note: why ?? "Added to To Do", symbol: why == nil ? "checklist" : "exclamationmark.triangle", failed: why != nil)
            }
        }
    }

    /// Shows something in the block of a type that is in this tab, or in a new
    /// one beside the active pane.
    func showBlock(_ type: String, _ args: [String: JSON] = [:]) {
        guard let tree = selectedTab?.paneTree, let pane = tree.activePane else { return Sounds.play(.error) }
        whereabouts(of: pane) { [weak self] at in
            // Who has gone to another tab meanwhile isn't called back.
            guard let self, selectedTab?.paneTree === tree else { return }
            show(type, args, beside: pane, at, in: tree)
        }
    }

    private func show(_ type: String, _ args: [String: JSON], beside pane: Pane, _ at: Whereabouts, in tree: PaneTree) {
        let host = if case .reached(let address, _) = at { address } else { host(of: pane) }
        if case .outOfReach = at { return open(type, args, beside: pane, at) }
        guard let there = tree.root.leaves().last(where: { self.type(of: $0) == type && self.host(of: $0) == host }) else { return open(type, args, beside: pane, at) }
        guard !args.isEmpty else { return goTo(there.id) }
        BlockModel.ask(.init(.inspect, id: there.id.uuidString), on: host) { [weak self] r in
            guard let self, selectedTab?.paneTree === tree else { return }
            // Before version 4 of the contract nothing said which method that is.
            let c = (try? r.get())?.contract, old = ["files": "go", "nvim": "open"][type]
            guard let again = c?.again ?? c?.methods.first(where: { $0.name == old })?.name else {
                there.clip = .init(note: "It gave no answer", symbol: "exclamationmark.triangle", failed: true)
                return goTo(there.id)
            }
            BlockModel.ask(.init(.call, id: there.id.uuidString, method: again, args: .object(args)), on: host) { [weak self] r in
                switch r {
                case .success(let reply) where reply.ok: break
                case .success(let reply): there.clip = .init(note: reply.error ?? "It gave no answer", symbol: "exclamationmark.triangle", failed: true)
                case .failure(let e): there.clip = .init(note: "\(e)", symbol: "exclamationmark.triangle", failed: true)
                }
                if self?.selectedTab?.paneTree === tree { self?.goTo(there.id) }
            }
        }
    }

    /// Opens a block beside the active pane, on its machine and in its folder,
    /// and goes to it.
    func openBlock(_ type: String, _ args: [String: JSON] = [:]) {
        guard let pane = selectedTab?.paneTree.activePane else { return Sounds.play(.error) }
        whereabouts(of: pane) { [weak self] in self?.open(type, args, beside: pane, $0) }
    }

    private func open(_ type: String, _ args: [String: JSON], beside pane: Pane, _ at: Whereabouts, isUpdated: Bool = false) {
        let keeper = keeper, host, folder: String?, address: String?
        // Pressed again while it is on its way.
        guard pane.reaching == nil else { return }
        switch at {
        case .own:
            (host, address) = (self.host(of: pane), nil)
            // One of a machine that the server isn't on, as a container is.
            folder = host != nil || !pane.cwdIsRemote ? pane.cwd : nil
            if host != nil { pane.reaching = .init(name: BlockModel.name(of: type), opens: true) }
        case .reached(let a, let f):
            (host, folder, address) = (a, f, a)
            pane.reaching = .init(name: CxRemote.display(a))
        case .outOfReach(let why): pane.clip = .init(note: why, symbol: "network.slash", failed: true); return
        }
        var args = args
        // Servers before 0.29 take their own `~` for a name; the block doesn't.
        if ["files", "review", "todo", "checks"].contains(type), args["path"] == nil, let folder, folder.hasPrefix("~") { args["path"] = .text(folder) }
        BlockModel.ask(.init(.open, type: type, args: args.isEmpty ? nil : .object(args), folder: folder,
                             beside: pane.host == nil && address == nil ? pane.id.uuidString : nil), on: host) { [weak keeper, weak self] r in
            if host != nil { pane.reaching = nil }
            guard let keeper else { return }
            switch r {
            case .success(let reply) where reply.ok:
                guard let id = reply.block.flatMap(UUID.init(uuidString:)) else { return }
                // That machine has no place for it: the session is kept elsewhere.
                if let there = address ?? pane.host { keeper.adopt(.init(pane: id.uuidString, beside: pane.id.uuidString, axis: .horizontal, cwd: folder,
                                                          type: reply.contract?.isAttachable == true ? nil : type, host: there,
                                                          streams: reply.contract?.programStreams)) }
                if keeper.pane(id: id) != nil { keeper.goTo(id) } else { keeper.awaited = id }
            case .success(let reply) where host != nil && Self.isTooOld(reply.error):
                if let address, !isUpdated, let self { return offerUpdate(for: type, on: address, pane: pane) { [weak self] in self?.open(type, args, beside: pane, at, isUpdated: true) } }
                pane.clip = .init(note: "Conterm X on \(CxRemote.display(host!)) is older and has no \(BlockModel.name(of: type)). Update it there", symbol: "exclamationmark.triangle", failed: true)
            case .success(let reply): pane.clip = .init(note: reply.error ?? "It can't be opened", symbol: "exclamationmark.triangle", failed: true)
            case .failure(let e):
                if let address { self?.cannotOpen(type, on: address, for: pane, e) { self?.open(type, args, beside: pane, at) } }
                else { pane.clip = .init(note: "\(e)", symbol: "exclamationmark.triangle", failed: true) }
            }
        }
    }
}
