import AppKit
import Combine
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

    /// What the page asks in a dialog. It does nothing else until it is answered.
    struct Question: Identifiable {
        enum Kind: Equatable { case tells, asks, wants(String) }
        let id = UUID()
        let kind: Kind, text: String
        fileprivate let answer: (Bool, String) -> Void
        fileprivate init(kind: Kind, text: String, answer: @escaping (Bool, String) -> Void) { self.kind = kind; self.text = text; self.answer = answer }
    }
    struct Touch: Equatable { let id = UUID(); let at: CGRect }

    let view: WKWebView
    private let host: String?
    private let world = WKContentWorld.world(name: "conterm")
    private let documents: PageDocument
    private var watching: Set<AnyCancellable> = []
    /// The version the block has given it, which is another when it wants the
    /// page loaded.
    private(set) var version: String?
    /// A server on the block's machine, and where it is reached from here.
    private var near: (there: URLComponents, here: URLComponents)?
    /// Its other ports that pages have asked for.
    private var reached: Set<Int> = []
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
    private var isUsed = false
    /// Requests of the page that are on their way.
    private var requests = 0
    /// The last number that a part was given, over all pages.
    private var last = 0
    /// What was last told of the page, to tell what is another since.
    private var known: [String]?
    /// Told where it is now, with the version that was for.
    var onPlace: ((JSON) -> Void)?
    var onSay: ((String) -> Void)?
    private var telling: Task<Void, Never>?
    private var saving: [ObjectIdentifier: URL] = [:]
    var downloads = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0]

    init(block: UUID, host: String?) {
        self.host = host
        documents = PageDocument(host: host)
        let how = WKWebViewConfiguration()
        how.websiteDataStore = Self.store(of: block)
        how.setURLSchemeHandler(documents, forURLScheme: PageDocument.scheme)
        how.preferences.isElementFullscreenEnabled = true
        // Its console and its parts, by a click with the right button.
        how.preferences.setValue(true, forKey: "developerExtrasEnabled")
        let c = how.userContentController
        c.addUserScript(.init(source: PageScript.hand, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: world))
        c.addUserScript(.init(source: PageScript.ear, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        view = WKWebView(frame: .init(x: 0, y: 0, width: 1100, height: 800), configuration: how)
        super.init()
        c.add(Ear(self), name: "contermLog")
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
        view.publisher(for: \.title).sink { [weak self] _ in self?.moved() }.store(in: &watching)
    }

    /// The page is gone for good.
    func close() {
        telling?.cancel()
        question?.answer(false, "")
        question = nil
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
    static func forget(_ block: UUID) {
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
        width = part.width
        guard part.version != version || version == nil else { return }
        let isFirst = version == nil
        version = part.version ?? ""
        if let file = part.file { near = nil; return load(PageDocument.url(file), again: !isFirst) }
        guard let there = part.address else { return }
        guard let host, let port = part.ownPort else { near = nil; return load(there, again: !isFirst) }
        let wanted = version
        reach(port, on: host) { [weak self] r in
            guard let self, version == wanted else { return }
            switch r {
            case .success(let here):
                let own = URLComponents(url: there, resolvingAgainstBaseURL: false)
                near = zip2(own, URLComponents(url: here, resolvingAgainstBaseURL: false))
                load(self.here(there), again: !isFirst)
            case .failure(let e): address = there.absoluteString; failure = e.description
            }
        }
    }
    private func reach(_ port: Int, on host: String, then: @escaping @MainActor (Result<URL, CxSocket.Failure>) -> Void) {
        reached.insert(port)
        FarFiles.forward("localhost", port, on: host, then: then)
    }

    private func load(_ u: URL?, again: Bool) {
        guard let u else { return }
        failure = nil
        // As it was scrolled, for a document that has changed.
        if again, view.url == u { answer(false); view.reloadFromOrigin() } else { send(URLRequest(url: u)) }
    }
    private func send(_ r: URLRequest) {
        answer(false)
        sent = r.url?.scheme == PageDocument.scheme ? r.url : nil
        view.load(r)
    }
    /// A page that asks something goes nowhere before it has an answer.
    func reload() {
        answer(false)
        failure = nil
        if view.url == nil { if let u = address.hasPrefix("/") ? PageDocument.url(address) : URL(string: address).map(here) { send(URLRequest(url: u)) } } else { view.reloadFromOrigin() }
    }
    func stop() { view.stopLoading() }
    func back() { answer(false); view.goBack() }
    func forward() { answer(false); view.goForward() }

    /// An address of the block's machine as it is reached from here, and back.
    private func here(_ u: URL) -> URL { swapped(u, near?.there, near?.here) }
    private func there(_ u: URL) -> URL { swapped(u, near?.here, near?.there) }
    private func swapped(_ u: URL, _ from: URLComponents?, _ to: URLComponents?) -> URL {
        guard let from, let to, var c = URLComponents(url: u, resolvingAgainstBaseURL: false), c.port == from.port, let port = FarFiles.localPort(u),
              port.1 == from.port ?? port.1 else { return u }
        c.host = to.host; c.port = to.port
        return c.url ?? u
    }

    private func moved() {
        guard let u = view.url, u.scheme != "about" else { return }
        let now = PageDocument.path(u) ?? there(u).absoluteString
        if now != address { address = now }
        let name = view.title ?? ""
        if name != title { title = name }
        // Both come one after the other, and some pages change them all the time.
        telling?.cancel()
        telling = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.15))
            guard !Task.isCancelled, let self else { return }
            onPlace?(.object(["address": .text(address), "title": .text(title), "version": .text(version ?? "")]))
        }
    }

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
            guard m.frameInfo.isMainFrame, let b = m.body as? [String: Any], let kind = b["kind"] as? String else { return }
            page?.heard(kind, b["text"] as? String ?? "", b["url"] as? String)
        }
    }
    private func heard(_ kind: String, _ text: String, _ url: String?) {
        switch kind {
        case "begin": requests += 1
        case "end": requests = max(0, requests - 1)
        default:
            guard let k = PageLog.Kind(rawValue: kind) else { return }
            log.add(k, text)
            if k == .failed, let url { reachToo(url) }
        }
    }
    /// A page of another machine that asks a second server there, by its port:
    /// that is made available too, and the page begins again.
    private func reachToo(_ url: String) {
        guard let host, near != nil, let u = URL(string: url), let (_, port) = FarFiles.localPort(u),
              port != near?.here.port, !reached.contains(port) else { return }
        reach(port, on: host) { [weak self] r in
            // Another port than the page asks for is no use to it.
            if case .success(let here) = r, here.port == port { self?.reload() }
        }
    }

    // MARK: For an agent

    struct Refusal: Error, CustomStringConvertible { let description: String; init(_ s: String) { description = s } }

    /// Does what the block asks, and gives what there is to say.
    func perform(_ what: String, _ args: JSON) async throws -> JSON {
        let seconds = args["timeout"]?.number ?? 30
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
        case "run": return .object(["result": try await run(args["code"]?.text ?? "")])
        default: throw Refusal("a page of this version can't \(what); update Conterm X there or here")
        }
    }

    private var head: [String] { [title.isEmpty ? address : "\(title) — \(address)"] + (question.map { [Self.told(of: $0)] } ?? []) }
    private static func told(of q: Question) -> String {
        switch q.kind {
        case .tells: "The page says “\(q.text)” and waits: answer yes"
        case .asks: "The page asks “\(q.text)” and waits: answer yes or no"
        case .wants(let d): "The page asks “\(q.text)”" + (d.isEmpty ? "" : " (“\(d)”)") + " and waits: answer yes and a text, or no"
        }
    }
    private static func whole(_ lines: [String]) -> String {
        var size = 0
        let some = lines.prefix { size += $0.count + 1; return size <= 40_000 }
        return some.joined(separator: "\n") + (some.count < lines.count ? "\n… and \(lines.count - some.count) more lines; read a part to see them" : "")
    }

    /// Until the page is there that the block means, and has loaded.
    private func arrive(at wanted: String?, within seconds: Double) async throws {
        let end = Date() + seconds
        while wanted != nil && version != wanted || view.isLoading && question == nil || view.url == nil && failure == nil {
            guard Date() < end else {
                if version == wanted || wanted == nil, view.url != nil { return }
                throw Refusal("the page is still loading")
            }
            try await Task.sleep(for: .seconds(0.05))
        }
    }

    private func read(_ part: String?) async throws -> [String] {
        if question != nil { return known ?? [] }
        let r = try await hand("cxPage.from(last); return cxPage.read(part)", ["part": part ?? NSNull(), "last": last])
        return r["lines"] as? [String] ?? []
    }

    /// Calls what is in the page. A dialog in it holds that up, and then there is
    /// nothing to give.
    private func hand(_ code: String, _ args: [String: Any]) async throws -> [String: Any] {
        let v = try await run(code, args, in: world) as? [String: Any] ?? [:]
        if let n = v["last"] as? Int { last = max(last, n) }
        if let p = v["problem"] as? String { throw Refusal(p) }
        return v
    }
    private func run(_ code: String, _ args: [String: Any], in world: WKContentWorld, within seconds: Double = 20) async throws -> Any? {
        let once = Once(), had = question?.id
        nonisolated(unsafe) var out: Any?
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<Void, any Error>) in
            view.callAsyncJavaScript(code, arguments: args, in: nil, in: world) { r in
                guard once.first() else { return }
                switch r {
                case .success(let v): out = v; c.resume()
                case .failure(let e):
                    let said = (e as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String
                    // The page went elsewhere meanwhile, which is what a click is for.
                    if said == nil { c.resume() } else { c.resume(throwing: Refusal(said ?? "")) }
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
            do { if let s = try await take(step) { said.append(s) } } catch {
                problem = (steps.count > 1 ? "Step \(i + 1), \(step["do"]?.text ?? "?"): " : "") + "\(error)"
                break
            }
            await settle()
        }
        let now = try await read(nil)
        known = now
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
            guard question != nil else { throw Refusal("the page asks nothing") }
            answer(step["yes"]?.flag ?? false, step["text"]?.text ?? "")
            return nil
        }
        if let question { throw Refusal(Self.told(of: question)) }
        switch what {
        case "back": guard view.canGoBack else { throw Refusal("there is no page before this one") }; view.goBack()
        case "forward": guard view.canGoForward else { throw Refusal("there is no page after this one") }; view.goForward()
        case "reload": reload()
        case "wait": try await wait(for: step, until: Date() + min(max(step["timeout"]?.number ?? 10, 1), 120))
        default:
            let r = try await hand("cxPage.from(last); return cxPage.act(step)", ["step": Self.plain(step), "last": last])
            show(r["at"])
            return r["said"] as? String
        }
        return nil
    }
    private func show(_ at: Any?) {
        guard let a = at as? [String: Double], let x = a["x"], let y = a["y"], let w = a["width"], let h = a["height"], view.window != nil else { return }
        let z = view.pageZoom * view.magnification
        touch = .init(at: CGRect(x: x * z, y: y * z, width: w * z, height: h * z))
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
        if let question { throw Refusal(Self.told(of: question)) }
        let v = try await run("const v = await (async () => {\n\(code)\n})(); return v === undefined ? 'null' : JSON.stringify(v) ?? JSON.stringify(String(v))", [:], in: .page)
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
        var frame: PageFrame?
        let size = view.frame.size
        defer { if let frame { frame.thaw() } else if view.frame.size != size, view.superview == nil { view.setFrameSize(size) } }
        if let part {
            let r = try await hand("cxPage.from(last); return cxPage.where(part)", ["part": part, "last": last])
            guard let a = r["at"] as? [String: Double] else { throw Refusal("it can't be seen") }
            let z = view.pageZoom
            how.rect = CGRect(x: a["x"]! * z, y: a["y"]! * z, width: a["width"]! * z, height: a["height"]! * z).insetBy(dx: -8, dy: -8).intersection(view.bounds)
            guard !how.rect.isEmpty else { throw Refusal("it can't be seen") }
        } else if whole {
            let high = (try? await run("return cxPage.height()", [:], in: world)) as? Double ?? 0
            frame = PageFrame.of(view)
            await frame?.freeze()
            // More than that is no picture that anybody reads.
            let height = min(max(high * view.pageZoom, view.bounds.height), 12_000)
            if frame == nil { view.setFrameSize(.init(width: view.frame.width, height: height)) } else { frame?.stretch(to: height) }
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
            if a.navigationType == .linkActivated, NSApp.isActive { NSWorkspace.shared.open(u) }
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
    func webView(_ v: WKWebView, didStartProvisionalNavigation n: WKNavigation?) { failure = nil; leaving = nil }
    func webView(_ v: WKWebView, didCommit n: WKNavigation?) {
        isDocument = v.url?.scheme == PageDocument.scheme && sent == nil
        requests = 0; log.begin(); moved()
    }
    /// A page of the web in a frame of a document is none.
    private func comesOfDocument(_ a: WKNavigationAction) -> Bool {
        isDocument && (a.sourceFrame.isMainFrame || a.targetFrame?.isMainFrame == false)
    }
    func webView(_ v: WKWebView, didFinish n: WKNavigation?) { moved() }
    func webView(_ v: WKWebView, didFailProvisionalNavigation n: WKNavigation?, withError e: any Error) { failed(e) }
    func webView(_ v: WKWebView, didFail n: WKNavigation?, withError e: any Error) { failed(e) }
    private func failed(_ e: any Error) {
        let e = e as NSError
        // It was stopped, or became a download.
        guard !(e.domain == NSURLErrorDomain && e.code == NSURLErrorCancelled), !(e.domain == "WebKitErrorDomain" && e.code == 102) else { return }
        failure = (e as? CxSocket.Failure)?.description ?? e.localizedDescription
        log.add(.failed, failure ?? "")
    }
    /// A page that stops working is loaded anew.
    func webViewWebContentProcessDidTerminate(_ v: WKWebView) {
        log.add(.failed, "the page stopped working and was loaded again")
        v.reload()
    }

    /// A server on the machine itself has a certificate that nobody has signed,
    /// and there is nobody in between.
    func webView(_ v: WKWebView, respondTo c: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let s = c.protectionSpace
        guard s.authenticationMethod == NSURLAuthenticationMethodServerTrust, ["localhost", "127.0.0.1", "::1"].contains(s.host) || s.host.hasSuffix(".localhost"),
              let trust = s.serverTrust else { return (.performDefaultHandling, nil) }
        return (.useCredential, URLCredential(trust: trust))
    }

    /// What wants a window of its own gets this one.
    func webView(_ v: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        guard let u = a.request.url else { return nil }
        if u.scheme != PageDocument.scheme || comesOfDocument(a) { send(a.request) }
        return nil
    }
    func webView(_ v: WKWebView, requestMediaCapturePermissionFor o: WKSecurityOrigin, initiatedByFrame f: WKFrameInfo, type: WKMediaCaptureType) async -> WKPermissionDecision { .deny }
    func webView(_ v: WKWebView, runOpenPanelWith p: WKOpenPanelParameters, initiatedByFrame f: WKFrameInfo) async -> [URL]? {
        guard let window = v.window, NSApp.isActive, !isUsed else {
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
        let (yes, text) = await ask(.wants(defaultText ?? ""), p)
        return yes ? text : nil
    }
    private func ask(_ kind: Question.Kind, _ text: String) async -> (Bool, String) {
        question?.answer(false, "")
        return await withCheckedContinuation { c in question = .init(kind: kind, text: String(text.prefix(2000))) { c.resume(returning: ($0, $1)) } }
    }

    func webView(_ v: WKWebView, navigationAction: WKNavigationAction, didBecome d: WKDownload) { d.delegate = self }
    func webView(_ v: WKWebView, navigationResponse: WKNavigationResponse, didBecome d: WKDownload) { d.delegate = self }
    func download(_ d: WKDownload, decideDestinationUsing r: URLResponse, suggestedFilename name: String) async -> URL? {
        let name = (name as NSString).lastPathComponent, folder = downloads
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
        onSay?("Saved \(to.lastPathComponent) in Downloads")
    }
    func download(_ d: WKDownload, didFailWithError e: any Error, resumeData: Data?) {
        saving[ObjectIdentifier(d)] = nil
        onSay?("The download failed: \(e.localizedDescription)")
    }
}
