import AppKit
import Combine
import WebKit

/// A window that a page has opened for a moment, as sites do to have somebody sign
/// in: the page waits for what it says. It stands over the page, with its address.
@MainActor final class PagePopup: NSObject, ObservableObject, Identifiable {
    let view: WKWebView, size: CGSize
    @Published private(set) var address = ""
    @Published private(set) var isLoading = false
    private unowned let page: WebPage
    /// Somebody has clicked in the page for it, and means what is typed for it.
    private let isWanted: Bool
    private var watching: Set<AnyCancellable> = []

    /// `how` is what WebKit gives for it: only so do the two know each other. It has
    /// the rules of the page with it, and what the page keeps.
    init(_ how: WKWebViewConfiguration, _ wants: WKWindowFeatures, of page: WebPage, isWanted: Bool) {
        self.page = page
        self.isWanted = isWanted
        size = CGSize(width: min(max(wants.width?.doubleValue ?? 480, 320), 1000), height: min(max(wants.height?.doubleValue ?? 620, 320), 900))
        view = WKWebView(frame: CGRect(origin: .zero, size: size), configuration: how)
        super.init()
        view.navigationDelegate = self
        view.uiDelegate = self
        view.isInspectable = true
        view.allowsLinkPreview = false
        view.publisher(for: \.isLoading).sink { [weak self] in self?.isLoading = $0 }.store(in: &watching)
        view.publisher(for: \.url).sink { [weak self] _ in self?.moved() }.store(in: &watching)
    }
    /// Only what has begun to be there, and not what is still waited for. An empty
    /// page has no address, also after one that had: whoever opened the window can
    /// write into it, and that isn't to stand under the name of another site.
    private func moved() {
        guard let u = view.backForwardList.currentItem?.url else { return }
        address = u.scheme == "about" ? "" : String(page.there(u).absoluteString.prefix(4096)).withoutControls
    }
    /// Only from the page it belongs to: in another one, somebody may be typing.
    func takeKeys() { if isWanted, let w = view.window, w.firstResponder === page.view { w.makeFirstResponder(view) } }
    func close() {
        watching = []
        view.stopLoading()
        view.navigationDelegate = nil
        view.uiDelegate = nil
        view.removeFromSuperview()
    }
}

extension PagePopup: WKNavigationDelegate, WKUIDelegate {
    func webView(_ v: WKWebView, decidePolicyFor a: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let u = a.request.url, !a.shouldPerformDownload, ["http", "https", "about", "blob", "data"].contains(u.scheme?.lowercased()) else { return .cancel }
        return page.mayLoad(u) ? .allow : .cancel
    }
    func webView(_ v: WKWebView, decidePolicyFor r: WKNavigationResponse) async -> WKNavigationResponsePolicy { r.canShowMIMEType ? .allow : .cancel }
    func webView(_ v: WKWebView, didCommit n: WKNavigation?) { moved() }
    func webView(_ v: WKWebView, respondTo c: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) { WebPage.trust(c) }
    func webViewDidClose(_ v: WKWebView) { page.closePopup() }
    func webView(_ v: WKWebView, createWebViewWith c: WKWebViewConfiguration, for a: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        // One is enough; what it would open is shown in it.
        if let u = a.request.url, a.navigationType == .linkActivated, page.mayLoad(u) { v.load(a.request) }
        return nil
    }
    func webView(_ v: WKWebView, decideMediaCapturePermissionsFor o: WKSecurityOrigin, initiatedBy f: WKFrameInfo, type: WKMediaCaptureType) async -> WKPermissionDecision { .deny }
    func webView(_ v: WKWebView, runOpenPanelWith p: WKOpenPanelParameters, initiatedByFrame f: WKFrameInfo) async -> [URL]? { nil }
}
