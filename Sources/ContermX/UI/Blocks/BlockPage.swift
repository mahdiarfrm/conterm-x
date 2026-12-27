#if os(macOS)
import CxCore
#endif
import SwiftUI
import WebKit

/// The part `page` of a block's view. One that the block wrote itself can use
/// the block, and nothing else of the app: `block.call(method, args)` gives a
/// promise, `block.state` is its state, and the event `state` tells of a change.
/// A page from an address is a page like any other.
///
/// The same file is in both apps.
@MainActor struct BlockPage {
    enum Source: Equatable { case address(URL), html(String) }
    let source: Source, about: String, state: JSON
    /// Another when the page is to be loaded again.
    let version: String?
    /// Around a page of the block's own, unless it says otherwise.
    let margin: Int
    let call: (String, JSON) async throws -> JSON
    /// For what leads elsewhere.
    let open: (URL) -> Void

    @MainActor final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandlerWithReply {
        var page: BlockPage
        fileprivate var shown: Source?
        private var version: String?
        fileprivate var told: JSON?
        init(_ p: BlockPage) { page = p }

        func webView(_ v: WKWebView, decidePolicyFor a: WKNavigationAction) async -> WKNavigationActionPolicy {
            guard let u = a.request.url else { return .cancel }
            // What is within the page is the page's own affair.
            if a.targetFrame?.isMainFrame == false { return .allow }
            switch page.source {
            case .html: if u.scheme == "about" { return .allow }
            case .address(let own): if a.targetFrame != nil, u.host() == own.host(), u.port == own.port { return .allow }
                // Where the address itself leads is no choice of the reader's.
                if a.targetFrame != nil, a.navigationType == .other, ["http", "https"].contains(u.scheme) { return .allow }
            }
            if a.navigationType == .linkActivated { leave(to: u) }
            return .cancel
        }
        func webView(_ v: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let u = a.request.url, a.navigationType == .linkActivated { leave(to: u) }
            return nil
        }
        private func leave(to u: URL) { if ["http", "https"].contains(u.scheme?.lowercased()) { page.open(u) } }

        func webView(_ v: WKWebView, didFinish n: WKNavigation?) { tell(v, again: true) }
        /// A page that stops working is loaded anew.
        func webViewWebContentProcessDidTerminate(_ v: WKWebView) { shown = nil; show(in: v) }

        func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) async -> (Any?, String?) {
            guard case .html = page.source, m.frameInfo.isMainFrame, m.webView?.url?.scheme == "about" else { return (nil, "not from here") }
            guard let b = m.body as? [String: Any], let method = b["method"] as? String,
                  let args = (b["args"] as? String).flatMap({ try? JSONDecoder().decode(JSON.self, from: Data($0.utf8)) }) else {
                return (nil, "write it as block.call(\"method\", { name: value })")
            }
            do { return (Self.text(try await page.call(method, args)), nil) } catch { return (nil, error.localizedDescription) }
        }

        fileprivate func show(in v: WKWebView) {
            if shown != page.source || version != page.version {
                // The page itself may have gone on to another address.
                if shown == page.source, case .address = page.source, let now = v.url, now.host() != nil { version = page.version; v.reloadFromOrigin(); return }
                shown = page.source
                version = page.version
                told = nil
                switch page.source {
                case .address(let u): v.load(URLRequest(url: u))
                case .html(let s): v.loadHTMLString(s, baseURL: nil)
                }
            } else { tell(v) }
        }
        private func tell(_ v: WKWebView, again: Bool = false) {
            guard case .html = page.source, v.url?.scheme == "about", again || told != page.state, !v.isLoading || again else { return }
            told = page.state
            v.evaluateJavaScript("window.block && (block.state = \(Self.text(page.state)), window.dispatchEvent(new Event('state')))", completionHandler: nil)
        }
        fileprivate static func text(_ j: JSON) -> String { (try? JSONEncoder().encode(j)).map { String(decoding: $0, as: UTF8.self) } ?? "null" }
    }

    func makeCoordinator() -> Coordinator { .init(self) }

    private func make(_ c: Coordinator) -> WKWebView {
        let how = WKWebViewConfiguration()
        // Nothing of it stays, and it sees nothing that other pages left.
        how.websiteDataStore = .nonPersistent()
        if case .html = source {
            let bridge = """
            window.block = { state: \(Coordinator.text(state)), call: (method, args) =>
              webkit.messageHandlers.block.postMessage({ method, args: JSON.stringify(args ?? {}) }).then(JSON.parse, (e) => { throw new Error(e.message ?? e) }) };
            """
            how.userContentController.addUserScript(.init(source: bridge, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            // It looks like the text around it unless it says otherwise.
            let look = "const s = document.createElement('style'); s.textContent = ':root { color-scheme: light dark; font: -apple-system-body; background: transparent } body { margin: \(margin)px }'; document.documentElement.prepend(s)"
            how.userContentController.addUserScript(.init(source: look, injectionTime: .atDocumentStart, forMainFrameOnly: true))
            how.userContentController.addScriptMessageHandler(c, contentWorld: .page, name: "block")
        }
        let v = WKWebView(frame: .zero, configuration: how)
        v.navigationDelegate = c
        v.uiDelegate = c
        v.allowsLinkPreview = false
        #if os(macOS)
        if case .html = source { v.setValue(false, forKey: "drawsBackground") }
        v.setAccessibilityLabel(about)
        #else
        if case .html = source { v.isOpaque = false; v.backgroundColor = .clear; v.scrollView.backgroundColor = .clear }
        v.accessibilityLabel = about
        #endif
        return v
    }
    private func update(_ v: WKWebView, _ c: Coordinator) { c.page = self; c.show(in: v) }
    private static func end(_ v: WKWebView) {
        v.stopLoading()
        v.configuration.userContentController.removeAllScriptMessageHandlers()
    }
}

#if os(macOS)
extension BlockPage: NSViewRepresentable {
    func makeNSView(context: Context) -> WKWebView { make(context.coordinator) }
    func updateNSView(_ v: WKWebView, context: Context) { update(v, context.coordinator) }
    static func dismantleNSView(_ v: WKWebView, coordinator: Coordinator) { end(v) }
}
#else
extension BlockPage: UIViewRepresentable {
    func makeUIView(context: Context) -> WKWebView { make(context.coordinator) }
    func updateUIView(_ v: WKWebView, context: Context) { update(v, context.coordinator) }
    static func dismantleUIView(_ v: WKWebView, coordinator: Coordinator) { end(v) }
}
#endif
