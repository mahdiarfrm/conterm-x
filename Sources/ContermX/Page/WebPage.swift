import AppKit
import Combine
import CryptoKit
import CxCore
import WebKit

/// A page that whoever looks can go on from, and that an agent reads and uses.
/// It belongs to the pane and not to what draws it, so it goes on while its tab
/// is in the background.
@MainActor final class WebPage: NSObject, ObservableObject {
    /// Where it is, as the block's machine has it: an address, or a file's path.
    @Published private(set) var address = ""
    @Published private(set) var title = ""
    @Published private(set) var isLoading = false
    @Published private(set) var progress = 0.0
    @Published private(set) var canGoBack = false
    @Published private(set) var canGoForward = false
    /// Why there is nothing to see.
    @Published private(set) var failure: String?
    @Published private(set) var log = PageLog()
    @Published private(set) var question: Question?
    /// Where something was done for somebody, for whoever looks to see it.
    @Published private(set) var touch: Touch?
    @Published private(set) var width: Int?
    /// How high the screen is that it is laid out for, where it has a `width`.
    @Published private(set) var height: Int?
    /// The screen it is laid out for, where that isn't up to the pane.
    var screen: PageScreen? { width.map { .init(width: $0, height: height) } }
    private var isAroundDark = true
    /// What the page is told the system is: what it is among, unless a block says so.
    func surround(isDark: Bool) { isAroundDark = isDark; dress() }
    private func dress() {
        let name: NSAppearance.Name = look.map { $0 == "dark" } ?? isAroundDark ? .darkAqua : .aqua
        if view.appearance?.name != name { view.appearance = NSAppearance(named: name) }
        sides?.dress()
    }
    /// Tries another one while its edge is dragged.
    func resize(to s: PageScreen) { width = s.width; height = s.height }
    /// It is shown for several screens at once.
    @Published private(set) var sides: PageSides?
    func showSides(_ on: Bool) {
        guard on != (sides != nil) else { return }
        sides?.close()
        sides = on ? PageSides(self) : nil
    }
    /// What it has opened over itself.
    @Published private(set) var popup: PagePopup?
    /// The site's own, and the colour that the page has at its top.
    @Published private(set) var icon: NSImage?
    @Published private(set) var ground: NSColor?
    /// Somebody else is at it, or was a moment ago.
    @Published private(set) var isInUse = false
    /// The user has taken it from whoever used it.
    @Published private(set) var isHeld = false
    private var resting: Task<Void, Never>?, iconOf = "", looking: Task<Void, Never>?
    /// Another each time a page begins to be there.
    @Published private(set) var comes = 0
    /// The machine it is of, unless that is this Mac.
    let host: String?
    /// `light` or `dark`, where it isn't told what the system is.
    @Published private(set) var look: String?
    /// Where it is in what shows it.
    @Published var placed = CGRect.zero
    private(set) lazy var pointer = PagePointer(self)

    /// What the page asks in a dialog. It does nothing else until it is answered.
    struct Question: Identifiable {
        enum Kind: Equatable {
            case tells, asks, wants(String)
            /// The app itself asks, whether a file may be saved: only for who sits here.
            case saves
        }
        let id = UUID()
        let kind: Kind, text: String
        fileprivate let answer: (Bool, String) -> Void
        fileprivate init(kind: Kind, text: String, answer: @escaping (Bool, String) -> Void) { self.kind = kind; self.text = text; self.answer = answer }
    }
    struct Touch: Equatable { let id = UUID(); let at: CGRect }

    let view: WKWebView
    /// What shows it now.
    weak var frame: PageFrame?
    /// Nil for a page of this Mac.
    private let way: FarWay?
    private let world = WKContentWorld.world(name: "conterm")
    private let documents: PageDocument
    private var watching: Set<AnyCancellable> = []
    /// The version the block has given it, which is another when it wants the
    /// page loaded.
    private(set) var version: String?
    /// On its way to where the block has sent it, before the page itself is asked.
    private var trip: Task<Void, Never>?
    /// When the page was let go to another, until that has begun to load. A way
    /// within the page never does.
    private var leaving: Date?
    /// The document that the app itself sends it to, until it goes there.
    private var sent: URL?
    /// Whether a document is what is there. What an action says of the frame it
    /// comes from can still be the page before.
    private var isDocument = false
    /// Whether it is being used for somebody, who must get nothing in front of
    /// the one that sits here.
    private var isUsed = false {
        didSet {
            if isUsed { wasUsed = true; isInUse = true }
            resting?.cancel()
            guard !isUsed, isInUse else { return }
            // Its next step comes as soon as it has thought about this one.
            resting = Task { [weak self] in
                try? await Task.sleep(for: .seconds(6))
                if !Task.isCancelled { self?.isInUse = false }
            }
        }
    }
    private var wasUsed = false
    /// Requests of the page that are on their way.
    private var requests = 0
    /// The last number that a part was given, over all pages.
    private var last = 0
    /// What was last told of the page, to tell what is another since.
    private var known: [String]?
    /// Told where it is now, with the version that was for.
    var onPlace: ((JSON) -> Void)?
    /// Told what came of something, and whether that is good.
    var onSay: ((String, Bool) -> Void)?
    private var telling: Task<Void, Never>?
    private var saving: [ObjectIdentifier: URL] = [:]
    /// The hosts whose files may be saved, and how many more of them before it is
    /// asked again.
    private var kept: [String: Int] = [:]
    /// When the page last stopped working.
    private var fell = Date.distantPast
    /// How often the page has asked something.
    private var questions = 0
    var downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]

    init(block: UUID, host: String?) {
        self.host = host
        documents = PageDocument(host: host)
        let how = WKWebViewConfiguration()
        how.websiteDataStore = Self.store(of: Self.name(of: block, on: host))
        how.setURLSchemeHandler(documents, forURLScheme: PageDocument.scheme)
        way = host.map { FarWay(to: $0, for: how) }
        // Its console and its parts, by a click with the right button.
        how.preferences.setValue(true, forKey: "developerExtrasEnabled")
        let c = how.userContentController
        c.addUserScript(.init(source: PageScript.hand, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: world))
        c.addUserScript(.init(source: PointScript.hand, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: world))
        c.addUserScript(.init(source: PageScript.ear, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        view = Hand(frame: .init(x: 0, y: 0, width: 1100, height: 800), configuration: how)
        super.init()
        c.add(Ear(self), name: "contermLog")
        c.add(Eye(self), contentWorld: world, name: "contermPoint")
        view.navigationDelegate = self
        view.uiDelegate = self
        view.isInspectable = true
        view.allowsBackForwardNavigationGestures = true
        view.allowsMagnification = true
        view.publisher(for: \.isLoading).sink { [weak self] in self?.isLoading = $0 }.store(in: &watching)
        view.publisher(for: \.estimatedProgress).sink { [weak self] in self?.progress = $0 }.store(in: &watching)
        view.publisher(for: \.canGoBack).sink { [weak self] in self?.canGoBack = $0 }.store(in: &watching)
        view.publisher(for: \.canGoForward).sink { [weak self] in self?.canGoForward = $0 }.store(in: &watching)
        view.publisher(for: \.url).sink { [weak self] _ in self?.moved() }.store(in: &watching)
        view.publisher(for: \.underPageBackgroundColor).combineLatest(view.publisher(for: \.themeColor)).sink { [weak self] under, theme in
            self?.tinge(theme ?? under)
        }.store(in: &watching)
        // White until there is a page, whatever is around it.
        view.alphaValue = 0
        view.publisher(for: \.title).sink { [weak self] _ in self?.moved() }.store(in: &watching)
    }

    /// The page is gone for good.
    func close() {
        telling?.cancel()
        trip?.cancel()
        looking?.cancel()
        closePopup()
        question?.answer(false, "")
        question = nil
        sides?.close()
        sides = nil
        view.stopLoading()
        view.configuration.userContentController.removeAllScriptMessageHandlers()
        view.navigationDelegate = nil
        view.uiDelegate = nil
        view.removeFromSuperview()
    }

    // MARK: What it keeps

    /// Each block has cookies of its own, for as long as it is there: whoever may
    /// use the page is signed in only where somebody has signed in here.
    private static func store(of block: UUID) -> WKWebsiteDataStore {
        guard !InstanceState.isolated else { return .nonPersistent() }
        var used = InstanceState.defaults.dictionary(forKey: storesKey) as? [String: Double] ?? [:]
        used[block.uuidString] = Date().timeIntervalSince1970
        // One may have been closed while the app wasn't there to hear of it.
        let old = used.filter { $0.value < Date().timeIntervalSince1970 - 30 * 86_400 }.keys
        old.forEach { used[$0] = nil }
        InstanceState.defaults.set(used, forKey: storesKey)
        old.compactMap(UUID.init(uuidString:)).forEach(forget)
        return WKWebsiteDataStore(forIdentifier: block)
    }
    private static let storesKey = "conterm.pageStores"
    /// Another machine names its blocks itself, and could name one like yours.
    private static func name(of block: UUID, on host: String?) -> UUID {
        guard let host else { return block }
        let d = Array(SHA256.hash(data: Data("\(host) \(block.uuidString)".utf8)))
        return NSUUID(uuidBytes: d) as UUID
    }
    static func forget(_ block: UUID, on host: String?) { forget(name(of: block, on: host)) }
    private static func forget(_ block: UUID) {
        guard !InstanceState.isolated else { return }
        if var used = InstanceState.defaults.dictionary(forKey: storesKey), used.removeValue(forKey: block.uuidString) != nil { InstanceState.defaults.set(used, forKey: storesKey) }
        Task {
            // Not while its last page still has it.
            for wait in [1, 5, 30] {
                try? await Task.sleep(for: .seconds(wait))
                guard await WKWebsiteDataStore.allDataStoreIdentifiers.contains(block) else { return }
                if (try? await WKWebsiteDataStore.remove(forIdentifier: block)) != nil { return }
            }
        }
    }

    // MARK: Going somewhere

    /// Shows what the block says, if that is another than before.
    func show(_ part: BlockView.Part) {
        width = part.width.map { min(max($0, 200), 4000) }
        height = part.browses == true && width != nil ? part.height.map { min(max(Int($0), 200), 8000) } : nil
        if part.look != look { look = part.look; dress() }
        pointer.show(part.notes ?? [])
        guard part.version != version || version == nil else { return }
        let isFirst = version == nil
        version = part.version ?? ""
        go(part.file.map(PageDocument.url) ?? part.address, again: !isFirst)
    }
    /// To an address as the block's machine has it.
    private func go(_ there: URL?, again: Bool) {
        guard let there else { return }
        trip?.cancel()
        trip = nil
        failure = nil
        remember()
        guard let way else { return load(there, again: again) }
        trip = Task { [weak self] in
            let to: Result<URL, any Error>
            do { to = .success(try await way.open(there)) } catch { to = .failure(error) }
            guard !Task.isCancelled, let self else { return }
            trip = nil
            switch to {
            case .success(let here): load(here, again: again)
            case .failure(let e): address = Self.told(there); failure = (e as? CxSocket.Failure)?.description ?? e.localizedDescription
            }
        }
    }

    private func load(_ u: URL, again: Bool) {
        address = told(u)
        // As it was scrolled, for a document that has changed.
        if again, view.url == u { answer(false); view.reloadFromOrigin() } else { send(URLRequest(url: u)) }
    }
    private static func told(_ u: URL) -> String { PageDocument.path(u) ?? u.absoluteString }
    private func told(_ u: URL) -> String { Self.told(way?.there(u) ?? u) }
    private func send(_ r: URLRequest) {
        answer(false)
        sent = r.url?.scheme == PageDocument.scheme ? r.url : nil
        view.load(r)
    }
    /// A page that asks something goes nowhere before it has an answer.
    func reload() {
        answer(false)
        go(address.hasPrefix("/") ? PageDocument.url(address) : URL(string: address), again: true)
    }
    func stop() { view.stopLoading() }
    /// To where a link leads that was clicked in the same page beside it.
    func follow(_ there: URL, from: URL?) {
        guard ["http", "https"].contains(there.scheme?.lowercased()) || there.scheme == PageDocument.scheme && address.hasPrefix("/") && from?.scheme == PageDocument.scheme else { return }
        go(there, again: false)
    }
    func back() { answer(false); step(view.backForwardList.backItem) { view.goBack() } }
    func forward() { answer(false); step(view.backForwardList.forwardItem) { view.goForward() } }
    /// WebKit passes over the places that a page went to by itself, and takes those
    /// for such that an agent went to. Where one has been, each is a step.
    private func step(_ to: WKBackForwardListItem?, _ byItself: () -> Void) {
        if wasUsed, let to { view.go(to: to) } else { byItself() }
    }

    /// Where it is and what it is called, of the page that is there. The view's own
    /// address is already that of a page still waited for, which would then stand
    /// above one that isn't from there.
    private func place() {
        guard failure == nil, trip == nil, let u = view.backForwardList.currentItem?.url, u.scheme != "about" else { return }
        let now = String(told(u).prefix(8192)), name = String((view.title ?? "").prefix(300)).withoutControls
        if now != address { address = now }
        if name != title { title = name }
    }
    private func moved() {
        place()
        // Both come one after the other, and some pages change them all the time.
        telling?.cancel()
        telling = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.15))
            guard !Task.isCancelled, let self, !address.isEmpty else { return }
            place()
            onPlace?(.object(["address": .text(address), "title": .text(title), "version": .text(version ?? "")]))
        }
    }

    private func tinge(_ c: NSColor?) {
        guard comes > 0 else { return }
        let now = c?.usingColorSpace(.sRGB).flatMap { $0.alphaComponent > 0.99 ? $0 : nil }
        if now != ground { ground = now }
    }

    // MARK: What it looks like from elsewhere

    /// The address there of one here.
    func there(_ u: URL) -> URL { way?.there(u) ?? u }
    /// Whether a window of the page may go there: one of another machine gets at
    /// nothing here.
    func mayLoad(_ u: URL) -> Bool { way.map { !FarWay.isNear(u) || $0.leads(u) } ?? true }

    /// Keeps how it looks now, for the next time that one is chosen.
    func remember() {
        guard host == nil, failure == nil, !view.isLoading, view.window != nil, PagePictures.key(address) != nil else { return }
        let at = address, how = WKSnapshotConfiguration()
        let w = view.bounds.width
        guard w > 200, view.bounds.height > 120 else { return }
        how.rect = CGRect(x: 0, y: 0, width: w, height: min(view.bounds.height, w * PagePictures.size.height / PagePictures.size.width))
        view.takeSnapshot(with: how) { image, _ in if let image { PagePictures.keep(image, for: at) } }
    }
    /// Once it has settled: its picture, and the icon of its site.
    private func arrived() {
        looking?.cancel()
        looking = Task { [weak self] in
            await self?.findIcon()
            try? await Task.sleep(for: .seconds(1.2))
            if !Task.isCancelled { self?.remember() }
        }
    }
    private func findIcon() async {
        guard let u = view.url, let h = u.host, ["http", "https"].contains(u.scheme) else { icon = nil; iconOf = ""; return }
        let site = "\(u.scheme ?? "")://\(h):\(u.port ?? 0)"
        guard site != iconOf else { return }
        iconOf = site
        icon = nil
        // Drawn by the page's own process, so that only a small PNG is read here.
        guard let s = (try? await run(PageScript.icon, [:], in: world, within: 6)) as? String, s.utf8.count < 100_000, iconOf == site,
              let d = Data(base64Encoded: s), let i = NSImage(data: d), i.isValid else { return }
        icon = i
    }

    /// The tools of WebKit for whoever builds pages: its parts, console and requests.
    func showTools() {
        let get = NSSelectorFromString("_inspector")
        guard view.responds(to: get), let tools = view.perform(get)?.takeUnretainedValue() as? NSObject else { return }
        let isThere = (tools.value(forKey: "isVisible") as? Bool) == true
        tools.perform(NSSelectorFromString(isThere ? "close" : "show"))
    }
    /// Takes it from whoever uses it, or gives it back.
    func hold(_ on: Bool) { isHeld = on; if on { isInUse = false; resting?.cancel() } }
    /// Without anything that was kept of it.
    func reloadAnew() { answer(false); if way == nil, view.url != nil { view.reloadFromOrigin() } else { reload() } }
    func clear() async {
        let store = view.configuration.websiteDataStore
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        reload()
    }
    /// All of it, as an image to paste elsewhere.
    func wholePicture() async -> NSImage? {
        guard let j = try? await picture(of: nil, whole: true), let d = j["data"]?.text.flatMap({ Data(base64Encoded: $0) }) else { return nil }
        return NSImage(data: d)
    }
    func pdf() async throws -> Data { try await view.pdf(configuration: .init()) }

    // MARK: Finding and size

    func find(_ text: String, forward: Bool = true) async -> Bool {
        let how = WKFindConfiguration()
        how.backwards = !forward
        return await withCheckedContinuation { c in view.find(text, configuration: how) { c.resume(returning: $0.matchFound) } }
    }
    func enlarge(by points: Double?) {
        zoom = points.map { min(max(zoom + $0 * 0.1, 0.5), 3) } ?? 1
    }
    @Published private(set) var zoom = 1.0

    func answer(_ yes: Bool, _ text: String = "") {
        guard let q = question else { return }
        question = nil
        q.answer(yes, text)
    }

    // MARK: What it says

    /// It must not keep the page, which keeps it.
    private final class Ear: NSObject, WKScriptMessageHandler {
        weak var page: WebPage?
        init(_ p: WebPage) { page = p }
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
            guard m.frameInfo.isMainFrame, m.webView === page?.view, let b = m.body as? [String: Any], let kind = b["kind"] as? String else { return }
            page?.heard(kind, b["text"] as? String ?? "", b["url"] as? String)
        }
    }
    /// Hears where the things are that something was said about.
    private final class Eye: NSObject, WKScriptMessageHandler {
        weak var page: WebPage?
        init(_ p: WebPage) { page = p }
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) { if m.frameInfo.isMainFrame, m.webView === page?.view { page?.pointer.placed(m.body) } }
    }
    private func heard(_ kind: String, _ text: String, _ url: String?) {
        // A page can say what it likes, and as often.
        let now = Date()
        if now.timeIntervalSince(since) > 1 { since = now; said = 0 }
        said += 1
        guard said <= 500 else { return }
        switch kind {
        case "begin": requests += 1
        case "end": requests = max(0, requests - 1)
        default:
            guard let k = PageLog.Kind(rawValue: kind) else { return }
            log.add(k, String(text.prefix(2000)))
            if k == .failed, let url { reachToo(url) }
        }
    }
    private var since = Date.distantPast, said = 0
    /// A page of another machine that asks a second server there, by its port:
    /// that is made available too, and the page begins again. Not for one from
    /// elsewhere, which has no business with the servers there.
    private func reachToo(_ url: String) {
        guard let way, let now = view.url, way.leads(now), let u = URL(string: url), FarFiles.localPort(u) != nil, !way.leads(u) else { return }
        Task { [weak self] in
            // Another port than the page asks for is no use to it.
            if let here = try? await way.open(u), here.port == u.port { self?.reload() }
        }
    }

    // MARK: For an agent

    struct Refusal: Error, CustomStringConvertible { let description: String; init(_ s: String) { description = s } }

    /// Does what the block asks, and gives what there is to say.
    func perform(_ what: String, _ args: JSON) async throws -> JSON {
        let seconds = args["timeout"]?.number ?? 30
        if isHeld, ["act", "run"].contains(what) { throw Refusal("the user has taken the page over. Go on with it only once they say so") }
        try await arrive(at: args["version"]?.text, within: what == "wait" ? seconds : 20)
        switch what {
        case "read":
            if let failure { throw Refusal("the page didn't load: \(failure)") }
            let part = args["part"]?.text, lines = try await read(part)
            if part == nil { known = lines }
            return .object(["text": .text(Self.whole(part == nil ? head + lines : lines))])
        case "act": return .object(["text": .text(try await act(args["steps"]?.items ?? []))])
        case "log":
            let lines = log.lines(onlyErrors: args["errors"]?.flag == true)
            return .object(["text": .text(lines.isEmpty ? "Nothing" : lines.joined(separator: "\n"))])
        case "picture": return try await picture(of: args["part"]?.text, whole: args["whole"]?.flag == true)
        case "wait":
            let before = try await read(nil)
            try await wait(for: args, until: Date() + seconds)
            let now = try await read(nil)
            known = now
            return .object(["text": .text(Self.whole(head + (PageLog.changes(from: before, to: now) ?? now)))])
        case "check":
            let lines = try await hand("cxPage.from(last); return cxPage.check()", ["last": last])["lines"] as? [String] ?? []
            return .object(["text": .text(lines.isEmpty ? "Nothing was found" : Self.whole(lines))])
        case "run": return .object(["result": try await run(args["code"]?.text ?? "")])
        default: throw Refusal("a page of this version can't \(what); update Conterm X there or here")
        }
    }

    private var head: [String] { place(); return [title.isEmpty ? address : "\(title) — \(address)"] + (question.map { [Self.told(of: $0)] } ?? []) + (popup.map { ["The page has opened a window for the user: \($0.address.isEmpty ? "still empty" : $0.address). The step close closes it"] } ?? []) }
    private static func told(of q: Question) -> String {
        switch q.kind {
        case .tells: "The page says “\(q.text)” and waits: answer yes"
        case .asks: "The page asks “\(q.text)” and waits: answer yes or no"
        case .wants(let d): "The page asks “\(q.text)”" + (d.isEmpty ? "" : " (“\(d)”)") + " and waits: answer yes and a text, or no"
        case .saves: "The app asks the user “\(q.text)” and waits; only the user can agree, and you can answer no"
        }
    }
    private static func whole(_ lines: [String]) -> String {
        var size = 0
        let some = lines.prefix { size += $0.count + 1; return size <= 40_000 }
        return some.joined(separator: "\n").withoutControls + (some.count < lines.count ? "\n… and \(lines.count - some.count) more lines; read a part to see them" : "")
    }

    /// Until the page is there that the block means, and has loaded.
    private func arrive(at wanted: String?, within seconds: Double) async throws {
        let end = Date() + seconds
        while wanted != nil && version != wanted || trip != nil || view.isLoading && question == nil || view.url == nil && failure == nil {
            guard Date() < end else {
                if version == wanted || wanted == nil, trip == nil, view.url != nil { return }
                throw Refusal("the page is still loading")
            }
            try await Task.sleep(for: .seconds(0.05))
        }
    }

    private func read(_ part: String?) async throws -> [String] {
        if question != nil { return known ?? [] }
        // What was there before is still in the view.
        if failure != nil { return [] }
        let r = try await hand("cxPage.from(last); return cxPage.read(part)", ["part": part ?? NSNull(), "last": last])
        return r["lines"] as? [String] ?? []
    }

    /// Calls what is in the page. A dialog in it holds that up, and then there is
    /// nothing to give.
    func hand(_ code: String, _ args: [String: Any]) async throws -> [String: Any] {
        if let failure { throw Refusal("the page didn't load: \(failure)") }
        let v = try await run(code, args, in: world) as? [String: Any] ?? [:]
        if let n = v["last"] as? Int { last = max(last, n) }
        if let p = v["problem"] as? String { throw Refusal(p) }
        return v
    }
    private func run(_ code: String, _ args: [String: Any], in world: WKContentWorld, within seconds: Double = 20) async throws -> Any? {
        let once = Once(), had = question?.id
        nonisolated(unsafe) var out: Any?
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, any Error>) in
            view.runUnasked(code, args, in: world) { r in
                guard once.first() else { return }
                switch r {
                case .success(let v): out = v; c.resume()
                case .failure(let e):
                    let said = (e as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String
                    // The page went elsewhere meanwhile, which is what a click is for.
                    if said == nil || (e as NSError).localizedDescription.contains("no longer reachable") || said?.contains("no longer reachable") == true { c.resume() } else { c.resume(throwing: Refusal(said ?? "")) }
                }
            }
            Task { [weak self] in
                let end = Date() + seconds
                while !once.isOver {
                    try? await Task.sleep(for: .seconds(0.05))
                    if let q = self?.question, q.id != had, once.first() { return c.resume() }
                    if Date() > end, once.first() { return c.resume(throwing: Refusal("the page gave no answer in \(Int(seconds)) seconds")) }
                    if self == nil, once.first() { return c.resume(throwing: Refusal("the page was closed")) }
                }
            }
        }
        return out
    }
    @MainActor private final class Once {
        private(set) var isOver = false
        func first() -> Bool { defer { isOver = true }; return !isOver }
    }

    private func act(_ steps: [JSON]) async throws -> String {
        guard !steps.isEmpty, steps.count <= 50 else { throw Refusal("give from 1 to 50 steps") }
        let before: [String]
        if let known { before = known } else { before = (try? await read(nil)) ?? [] }
        let was = address, heard = log.count
        var said: [String] = [], problem: String?
        isUsed = true
        defer { isUsed = false }
        for (i, step) in steps.enumerated() {
            if isHeld { problem = "The user has taken the page over. Go on with it only once they say so"; break }
            do { if let s = try await take(step) { said.append(s) } } catch {
                problem = (steps.count > 1 ? "Step \(i + 1), \(step["do"]?.text ?? "?"): " : "") + "\(error)"
                break
            }
            await settle()
        }
        let now = try await read(nil)
        known = now
        place()
        var out = said
        if let question { out.append(Self.told(of: question)) }
        if address != was { out.append("Now at " + (title.isEmpty ? address : "\(title) — \(address)")) }
        if let failure { out.append("The page didn't load: \(failure)") }
        out += log.lines(onlyErrors: true, after: heard).map { "! " + $0 }
        if let changes = PageLog.changes(from: before, to: now) { out += changes } else { out += now }
        if out.isEmpty { out = ["Nothing has changed on the page"] }
        // What was done before it is worth knowing too.
        if let problem { throw Refusal(steps.count > 1 && out != ["Nothing has changed on the page"] ? problem + "\nUntil then:\n" + Self.whole(out) : problem) }
        return Self.whole(out)
    }

    private func take(_ step: JSON) async throws -> String? {
        let what = step["do"]?.text ?? ""
        if what == "answer" {
            guard let question else { throw Refusal("the page asks nothing") }
            let yes = step["yes"]?.flag ?? false
            if yes, question.kind == .saves { throw Refusal("only the user can agree to that, in the app") }
            answer(yes, step["text"]?.text ?? "")
            return nil
        }
        if let question { throw Refusal(Self.told(of: question)) }
        switch what {
        case "back": guard view.canGoBack else { throw Refusal("there is no page before this one") }; back()
        case "forward": guard view.canGoForward else { throw Refusal("there is no page after this one") }; forward()
        case "reload": reload()
        case "close": guard popup != nil else { throw Refusal("the page has no window open") }; closePopup()
        case "wait": try await wait(for: step, until: Date() + min(max(step["timeout"]?.number ?? 10, 1), 120))
        default:
            let r = try await hand("cxPage.from(last); return cxPage.act(step)", ["step": Self.plain(step), "last": last])
            show(r["at"])
            return r["said"] as? String
        }
        return nil
    }
    private func show(_ at: Any?) { if view.window != nil, let r = rect(at) { touch = .init(at: r) } }
    /// How many points one of the page's pixels has.
    var scale: Double { view.pageZoom * view.magnification }
    /// What the page says of where something is, in points of its view.
    func rect(_ v: Any?) -> CGRect? {
        guard let a = v as? [String: Double], let x = a["x"], let y = a["y"], let w = a["width"], let h = a["height"], [x, y, w, h].allSatisfy(\.isFinite) else { return nil }
        let z = scale
        return CGRect(x: x * z, y: y * z, width: w * z, height: h * z)
    }
    /// Asks the page itself, whose word is all there is.
    func ask(_ code: String, _ args: [String: Any]) async throws -> Any? {
        guard question == nil else { return nil }
        return try await run(code, args, in: .page, within: 5)
    }
    func picture(at r: CGRect) async -> Data? {
        let how = WKSnapshotConfiguration()
        how.rect = r.intersection(view.bounds)
        guard !how.rect.isEmpty, let image = try? await view.takeSnapshot(configuration: how) else { return nil }
        return Self.png(image)?.0
    }

    /// Until what was done has had its effect: the next page is there, requests
    /// are answered, and nothing has moved for a moment.
    private func settle() async {
        let start = Date()
        var end = start + 5
        // A click takes a moment to become the way to another page.
        try? await Task.sleep(for: .seconds(0.12))
        while Date() < end, question == nil {
            if view.isLoading || leaving.map({ $0.timeIntervalSinceNow > -1 }) == true { end = max(end, start + 15) } else {
                let quiet = (try? await run("return cxPage.quiet()", [:], in: world, within: 2)) as? Double ?? 0
                if requests == 0, quiet > 180 { return }
            }
            try? await Task.sleep(for: .seconds(0.05))
        }
    }

    private func wait(for what: JSON, until end: Date) async throws {
        let text = what["text"]?.text, gone = what["gone"]?.text, place = what["address"]?.text
        guard text != nil || gone != nil || place != nil else { throw Refusal("say what to wait for: text, gone or address") }
        while true {
            if !view.isLoading, place.map(address.contains) ?? true {
                let r = try? await hand("return cxPage.has(want)", ["want": Self.plain(.object(some: ["text": text.map { .text($0) }, "gone": gone.map { .text($0) }]))])
                if r?["text"] as? Bool == true, r?["gone"] as? Bool == true { return }
            }
            if let question { throw Refusal(Self.told(of: question)) }
            guard Date() < end else {
                throw Refusal("timed out: " + (text.map { "“\($0)” is not on the page" } ?? gone.map { "“\($0)” is still on the page" } ?? "the page is at \(address)"))
            }
            try await Task.sleep(for: .seconds(0.1))
        }
    }

    private func run(_ code: String) async throws -> JSON {
        if let failure { throw Refusal("the page didn't load: \(failure)") }
        if let question { throw Refusal(Self.told(of: question)) }
        let v = try await run("const v = await (async () => {\n\(code)\n})(); return v === undefined ? 'null' : JSON.stringify(v) ?? JSON.stringify(String(v))", [:], in: .page)
        if let s = v as? String, s.utf8.count > 1 << 20 { throw Refusal("that gives more than 1 MB; ask for less") }
        return try (v as? String).map { try JSONDecoder().decode(JSON.self, from: Data($0.utf8)) } ?? .null
    }
    private static func plain(_ j: JSON) -> Any {
        (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(j), options: .fragmentsAllowed)) ?? NSNull()
    }

    // MARK: Pictures

    /// As it looks, one pixel for each point.
    private func picture(of part: String?, whole: Bool) async throws -> JSON {
        if let failure { throw Refusal("the page didn't load: \(failure)") }
        let how = WKSnapshotConfiguration()
        var shown: PageFrame?
        let size = view.frame.size
        defer { if let shown { shown.thaw() } else if view.frame.size != size, view.superview == nil { view.setFrameSize(size) } }
        if let part {
            let r = try await hand("cxPage.from(last); return cxPage.where(part)", ["part": part, "last": last])
            guard let a = r["at"] as? [String: Double] else { throw Refusal("it can't be seen") }
            let z = view.pageZoom
            how.rect = CGRect(x: a["x"]! * z, y: a["y"]! * z, width: a["width"]! * z, height: a["height"]! * z).insetBy(dx: -8, dy: -8).intersection(view.bounds)
            guard !how.rect.isEmpty else { throw Refusal("it can't be seen") }
        } else if whole {
            let high = (try? await run("return cxPage.height()", [:], in: world)) as? Double ?? 0
            shown = PageFrame.of(view)
            await shown?.freeze()
            // More than that is no picture that anybody reads.
            let height = min(max(high * view.pageZoom, view.bounds.height), 12_000)
            if let shown { shown.stretch(to: height) } else { view.setFrameSize(.init(width: view.frame.width, height: height)) }
            try? await Task.sleep(for: .seconds(0.3))
        }
        let image = try await view.takeSnapshot(configuration: how)
        guard let (d, w, h) = Self.png(image) else { throw Refusal("the page gave no picture") }
        return .object(["data": .text(d.base64EncodedString()), "width": .integer(w), "height": .integer(h)])
    }
    private static func png(_ image: NSImage) -> (Data, Int, Int)? {
        // Models take no picture that is higher.
        let by = min(1, 1600 / max(image.size.width, 1), 8000 / max(image.size.height, 1))
        let w = Int((image.size.width * by).rounded()), h = Int((image.size.height * by).rounded())
        guard w > 0, h > 0, let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                       isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: .init(x: 0, y: 0, width: w, height: h))
        return rep.representation(using: .png, properties: [:]).map { ($0, w, h) }
    }
}

private func zip2<A, B>(_ a: A?, _ b: B?) -> (A, B)? { if let a, let b { (a, b) } else { nil } }

// MARK: - What the page wants of the app

extension WebPage: WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    func webView(_ v: WKWebView, decidePolicyFor a: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let u = a.request.url, let scheme = u.scheme?.lowercased() else { return .cancel }
        if a.shouldPerformDownload { return .download }
        switch scheme {
        case "http", "https", "about", "blob", "data":
            // It means the machine that it is from, and here that would be this Mac.
            if let way, a.targetFrame?.isMainFrame ?? true, FarWay.isNear(u), !way.leads(u) {
                go(u, again: false)
                return .cancel
            }
            if a.targetFrame?.isMainFrame ?? true { leaving = Date() }
            return .allow
        // Documents lead to documents. A page of the web that did could have a
        // file of this machine read as if it were its own words.
        case PageDocument.scheme:
            guard u == sent || comesOfDocument(a) || [.reload, .backForward].contains(a.navigationType) else {
                log.add(.failed, "a page of the web can't open the file \(PageDocument.path(u) ?? "")")
                return .cancel
            }
            sent = nil
            if a.targetFrame?.isMainFrame ?? true { leaving = Date() }
            return .allow
        case "mailto", "tel", "sms":
            if isByHand { NSWorkspace.shared.open(u) }
            return .cancel
        // A script can click as well as anyone, so nothing else is started.
        default:
            log.add(.info, "a link to another app wasn't opened: \(u.absoluteString.prefix(200))")
            return .cancel
        }
    }
    func webView(_ v: WKWebView, decidePolicyFor r: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if r.isForMainFrame, let h = r.response as? HTTPURLResponse, h.statusCode >= 400 { log.add(.failed, "GET \(h.url?.absoluteString ?? "") gave \(h.statusCode)") }
        return r.canShowMIMEType ? .allow : .download
    }
    /// Whether somebody here has just clicked or pressed a key in it. A script can
    /// click as well, and so can an agent.
    private var isByHand: Bool { !isUsed && NSApp.isActive && ProcessInfo.processInfo.systemUptime - ((view as? Hand)?.at ?? 0) < 2 }
    fileprivate final class Hand: WKWebView {
        var at: TimeInterval = 0
        override func mouseDown(with e: NSEvent) { at = e.timestamp; super.mouseDown(with: e) }
        override func mouseUp(with e: NSEvent) { at = e.timestamp; super.mouseUp(with: e) }
        override func keyDown(with e: NSEvent) { at = e.timestamp; super.keyDown(with: e) }
    }

    func webView(_ v: WKWebView, didStartProvisionalNavigation n: WKNavigation?) { failure = nil; leaving = nil }
    func webView(_ v: WKWebView, didCommit n: WKNavigation?) {
        isDocument = v.url?.scheme == PageDocument.scheme && sent == nil
        if isDocument { closePopup() }
        requests = 0; questions = 0; log.begin(); moved()
        pointer.leave()
        comes += 1
        v.alphaValue = 1
        tinge(v.themeColor ?? v.underPageBackgroundColor)
    }
    /// A page of the web in a frame of a document is none. Its origin doesn't tell,
    /// since a frame has the limits of the document around it. Neither is a window
    /// that a page before has opened, which can still send this one elsewhere.
    private func comesOfDocument(_ a: WKNavigationAction) -> Bool {
        isDocument && a.sourceFrame.webView === view && (a.sourceFrame.isMainFrame || a.targetFrame?.isMainFrame == false && ![a.sourceFrame.request.url?.scheme, a.sourceFrame.securityOrigin.protocol].contains { ["http", "https"].contains($0) })
    }
    func webView(_ v: WKWebView, didFinish n: WKNavigation?) { moved(); arrived(); if !pointer.notes.isEmpty { pointer.track() } }
    func webView(_ v: WKWebView, didFailProvisionalNavigation n: WKNavigation?, withError e: any Error) { failed(e) }
    func webView(_ v: WKWebView, didFail n: WKNavigation?, withError e: any Error) { failed(e) }
    private func failed(_ e: any Error) {
        let e = e as NSError
        // It was stopped, or became a download.
        guard !(e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled), !(e.domain == "WebKitErrorDomain" && e.code == 102) else { return }
        // Nothing of the page before is to be seen now.
        if let u = e.userInfo[NSURLErrorFailingURLErrorKey] as? URL { address = told(u) }
        failure = (e as? CxSocket.Failure)?.description ?? e.localizedDescription
        log.add(.failed, failure ?? "")
    }
    /// A page that stops working is loaded anew, but not one that does so each time.
    func webViewWebContentProcessDidTerminate(_ v: WKWebView) {
        defer { fell = Date() }
        guard fell.timeIntervalSinceNow < -30 else {
            failure = "The page stopped working twice"
            return log.add(.failed, "the page stopped working again, and was not loaded")
        }
        log.add(.failed, "the page stopped working and was loaded again")
        v.reload()
    }

    /// A server on the machine itself has a certificate that nobody has signed,
    /// and there is nobody in between.
    func webView(_ v: WKWebView, respondTo c: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) { Self.trust(c) }
    static func trust(_ c: URLAuthenticationChallenge) -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let s = c.protectionSpace
        guard s.authenticationMethod == NSURLAuthenticationMethodServerTrust, ["localhost", "127.0.0.1", "::1"].contains(s.host) || s.host.hasSuffix(".localhost"),
              let trust = s.serverTrust else { return (.performDefaultHandling, nil) }
        return (.useCredential, URLCredential(trust: trust))
    }

    /// What wants a window of its own gets this one, unless it is a small one that the
    /// page wants to hear from again.
    func webView(_ v: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures w: WKWindowFeatures) -> WKWebView? {
        let isEmpty = a.request.url.map { $0.absoluteString.isEmpty || $0.scheme == "about" } ?? true
        if w.width != nil || w.height != nil || isEmpty {
            // A page alone opens none: somebody has clicked, or an agent has.
            guard isByHand || isUsed, isEmpty || a.request.url.map({ ["http", "https"].contains($0.scheme?.lowercased()) && mayLoad($0) }) == true else {
                log.add(.info, "the page wanted to open a window, which nobody had asked for")
                return nil
            }
            closePopup()
            let p = PagePopup(c, w, of: self, isWanted: isByHand)
            popup = p
            return p.view
        }
        guard let u = a.request.url else { return nil }
        if u.scheme != PageDocument.scheme || comesOfDocument(a) { send(a.request) }
        return nil
    }
    func closePopup() { popup?.close(); popup = nil }
    func webView(_ v: WKWebView, decideMediaCapturePermissionsFor o: WKSecurityOrigin, initiatedBy f: WKFrameInfo, type: WKMediaCaptureType) async -> WKPermissionDecision { .deny }
    func webView(_ v: WKWebView, runOpenPanelWith p: WKOpenPanelParameters, initiatedByFrame f: WKFrameInfo) async -> [URL]? {
        guard let window = v.window, isByHand else {
            log.add(.info, "the page wants a file, which the user has to choose")
            return nil
        }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = p.allowsMultipleSelection
        panel.canChooseDirectories = p.allowsDirectories
        return await panel.beginSheetModal(for: window) == .OK ? panel.urls : nil
    }

    func webView(_ v: WKWebView, runJavaScriptAlertPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo) async { _ = await ask(.tells, m) }
    func webView(_ v: WKWebView, runJavaScriptConfirmPanelWithMessage m: String, initiatedByFrame f: WKFrameInfo) async -> Bool { await ask(.asks, m).0 }
    func webView(_ v: WKWebView, runJavaScriptTextInputPanelWithPrompt p: String, defaultText: String?, initiatedByFrame f: WKFrameInfo) async -> String? {
        let (yes, text) = await ask(.wants(String((defaultText ?? "").prefix(2000)).withoutControls), p)
        return yes ? text : nil
    }
    private func ask(_ kind: Question.Kind, _ text: String) async -> (Bool, String) {
        question?.answer(false, "")
        questions += 1
        // One that never stops asking would keep the pane for itself.
        guard questions <= 30 else { question = nil; return (false, "") }
        return await withCheckedContinuation { c in question = .init(kind: kind, text: String(text.prefix(2000)).withoutControls) { c.resume(returning: ($0, $1)) } }
    }

    func webView(_ v: WKWebView, navigationAction: WKNavigationAction, didBecome d: WKDownload) { d.delegate = self }
    func webView(_ v: WKWebView, navigationResponse: WKNavigationResponse, didBecome d: WKDownload) { d.delegate = self }
    func download(_ d: WKDownload, decideDestinationUsing r: URLResponse, suggestedFilename name: String) async -> URL? {
        let name = String((name as NSString).lastPathComponent.withoutControls.suffix(200)), folder = downloads
        let from = r.url?.host ?? d.originalRequest?.url?.host
        if let left = kept[from ?? ""], left > 0 { kept[from ?? ""] = left - 1 } else {
            guard await ask(.saves, "Save “\(name)” in Downloads?").0 else { return nil }
            // Not at once again for the same site, but it can't fill the disk either.
            if let from { kept[from] = 20 }
        }
        let base = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var to = folder.appendingPathComponent(name), n = 1
        while FileManager.default.fileExists(atPath: to.path) { n += 1; to = folder.appendingPathComponent("\(base) \(n)" + (ext.isEmpty ? "" : ".\(ext)")) }
        saving[ObjectIdentifier(d)] = to
        return to
    }
    func downloadDidFinish(_ d: WKDownload) {
        guard var to = saving.removeValue(forKey: ObjectIdentifier(d)) else { return }
        // As from any browser, so that the system asks before it is run.
        var from = URLResourceValues()
        from.quarantineProperties = [kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String]
        if (try? to.resourceValues(forKeys: [.quarantinePropertiesKey]))?.quarantineProperties == nil { try? to.setResourceValues(from) }
        log.add(.info, "saved \(to.lastPathComponent) to the downloads of the user's Mac")
        onSay?("Saved \(to.lastPathComponent) in Downloads", true)
    }
    func download(_ d: WKDownload, didFailWithError e: any Error, resumeData: Data?) {
        saving[ObjectIdentifier(d)] = nil
        onSay?("The download failed: \(e.localizedDescription)", false)
    }
}
