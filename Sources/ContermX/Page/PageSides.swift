import AppKit
import Combine
import CxCore
import WebKit

/// The same page for other screens, beside the one that is used. They go where
/// that goes and scroll with it, share what it is signed in to, and do nothing
/// by themselves.
@MainActor final class PageSides: NSObject, ObservableObject {
    /// One that only follows.
    @MainActor final class Side: NSObject, Identifiable {
        let screen: PageScreen, view: WKWebView
        nonisolated var id: PageScreen { screen }
        fileprivate let way: FarWay?
        fileprivate var trip: Task<Void, Never>?
        fileprivate init(_ screen: PageScreen, like page: WebPage) {
            self.screen = screen
            let how = WKWebViewConfiguration()
            how.websiteDataStore = page.view.configuration.websiteDataStore
            how.setURLSchemeHandler(PageDocument(host: page.host), forURLScheme: PageDocument.scheme)
            // The rules that keep a page of another machine there are its own.
            way = page.host.map { FarWay(to: $0, for: how) }
            view = WKWebView(frame: .init(x: 0, y: 0, width: screen.width, height: screen.height ?? 800), configuration: how)
            view.allowsLinkPreview = false
        }
        func go(to there: URL, again: Bool) {
            trip?.cancel()
            guard let way else { return load(there, again) }
            trip = Task { [weak self] in
                guard let here = try? await way.open(there), !Task.isCancelled else { return }
                self?.load(here, again)
            }
        }
        private func load(_ u: URL, _ again: Bool) { if again, view.url == u { view.reloadFromOrigin() } else { view.load(URLRequest(url: u)) } }
    }

    let main: PageScreen, others: [Side]
    private unowned let page: WebPage
    private var watching: Set<AnyCancellable> = []
    private let world = WKContentWorld.world(name: "conterm")
    /// Who was scrolled last by hand; the others follow that one.
    private weak var leader: WKWebView?
    private var led = Date.distantPast

    init(_ page: WebPage) {
        self.page = page
        let all: [PageScreen] = [.phone, .tablet, .laptop]
        main = .laptop
        others = all.filter { [main] in $0 != main }.map { Side($0, like: page) }
        super.init()
        for s in others {
            s.view.navigationDelegate = self
            s.view.uiDelegate = self
            listen(to: s.view)
        }
        listen(to: page.view)
        page.$address.combineLatest(page.$comes).dropFirst()
            // An address and its page come one after the other.
            .debounce(for: .seconds(0.12), scheduler: DispatchQueue.main)
            .sink { [weak self] _, comes in self?.follow(comes) }.store(in: &watching)
        dress()
        follow(page.comes)
    }
    func close() {
        watching = []
        for v in [page.view] + others.map(\.view) { v.configuration.userContentController.removeScriptMessageHandler(forName: "contermSide", contentWorld: world) }
        for s in others { s.trip?.cancel(); s.view.stopLoading(); s.view.navigationDelegate = nil; s.view.uiDelegate = nil; s.view.removeFromSuperview() }
    }

    func dress() { for s in others { s.view.appearance = page.view.appearance } }

    private var came = -1, address = ""
    private func follow(_ comes: Int) {
        // Within an app the address changes and no page comes; loaded, it is the same place.
        guard page.failure == nil, !page.address.isEmpty, came != comes || address != page.address else { return }
        let isAgain = address == page.address
        came = comes; address = page.address
        guard let u = address.hasPrefix("/") ? PageDocument.url(address) : URL(string: address) else { return }
        for s in others { s.go(to: u, again: isAgain) }
    }

    // MARK: Scrolling

    private static let ear = """
    window.cxSide ??= (() => {
      let due = false;
      const far = () => Math.max(1, document.documentElement.scrollHeight - innerHeight);
      addEventListener('scroll', () => {
        if (due) return;
        due = true;
        requestAnimationFrame(() => { due = false; try { webkit.messageHandlers.contermSide.postMessage(scrollY / far()); } catch { } });
      }, { passive: true });
      return { to: f => scrollTo({ top: f * far(), behavior: 'instant' }) };
    })();
    """
    private final class Ear: NSObject, WKScriptMessageHandler {
        weak var sides: PageSides?
        init(_ s: PageSides) { sides = s }
        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
            if m.frameInfo.isMainFrame, let v = m.webView, let f = m.body as? Double, f.isFinite { sides?.scrolled(v, to: min(max(f, 0), 1)) }
        }
    }
    private func listen(to v: WKWebView) {
        let c = v.configuration.userContentController
        c.removeScriptMessageHandler(forName: "contermSide", contentWorld: world)
        c.add(Ear(self), contentWorld: world, name: "contermSide")
        c.addUserScript(.init(source: Self.ear, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: world))
        if v === page.view { v.runUnasked(Self.ear, in: world) { _ in } }
    }
    private func scrolled(_ v: WKWebView, to f: Double) {
        // One that follows tells of it too, and would lead the others back.
        if let leader, leader !== v, led.timeIntervalSinceNow > -0.4 { return }
        leader = v
        led = Date()
        for o in [page.view] + others.map(\.view) where o !== v { o.runUnasked("window.cxSide?.to(f)", ["f": f], in: world) { _ in } }
    }
}

extension PageSides: WKNavigationDelegate, WKUIDelegate {
    /// What is clicked there is followed by the page itself, and so by all.
    func webView(_ v: WKWebView, decidePolicyFor a: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let u = a.request.url, !a.shouldPerformDownload, let side = others.first(where: { $0.view === v }) else { return .cancel }
        guard a.targetFrame?.isMainFrame ?? true else { return ["http", "https", "about", "blob", "data", PageDocument.scheme].contains(u.scheme?.lowercased()) ? .allow : .cancel }
        if a.navigationType == .linkActivated || a.navigationType == .formSubmitted {
            if a.navigationType == .linkActivated { page.follow(side.way?.there(u) ?? u, from: v.url) }
            return .cancel
        }
        if u.scheme == PageDocument.scheme { return page.address.hasPrefix("/") ? .allow : .cancel }
        guard ["http", "https", "about"].contains(u.scheme?.lowercased()) else { return .cancel }
        if let way = side.way, FarWay.isNear(u), !way.leads(u) { side.go(to: u, again: false); return .cancel }
        return .allow
    }
    func webView(_ v: WKWebView, decidePolicyFor r: WKNavigationResponse) async -> WKNavigationResponsePolicy { r.canShowMIMEType ? .allow : .cancel }
    func webView(_ v: WKWebView, respondTo c: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) { WebPage.trust(c) }
    func webView(_ v: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? { nil }
    func webView(_ v: WKWebView, decideMediaCapturePermissionsFor o: WKSecurityOrigin, initiatedBy f: WKFrameInfo, type: WKMediaCaptureType) async -> WKPermissionDecision { .deny }
    func webView(_ v: WKWebView, runOpenPanelWith p: WKOpenPanelParameters, initiatedByFrame f: WKFrameInfo) async -> [URL]? { nil }
}
