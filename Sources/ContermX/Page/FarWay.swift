import Combine
import CxCore
import Foundation
import Network
import WebKit

/// How a page of another machine gets what it shows: by way of that machine, as
/// if the browser ran there. What is on such a page is read back there, so it
/// must not get at what only this Mac can reach: its own servers, the router,
/// others in the same network.
///
/// A proxy takes all but what WebKit looks for on this Mac whatever proxy it has,
/// which is `localhost` and addresses in numbers. Those are blocked, unless it is
/// a port that was opened here for one over there.
@MainActor final class FarWay {
    private let host: String
    private let how: WKWebViewConfiguration
    /// The ports here that lead there, and where to.
    private(set) var ports: [Int: (name: String, port: Int)] = [:]
    private var fence: WKContentRuleList?
    /// Which proxy it has.
    private var proxy: Process?
    private var ends: AnyCancellable?
    private static let most = 12

    init(to host: String, for how: WKWebViewConfiguration) {
        self.host = host
        self.how = how
        // It speaks to other computers without a proxy.
        let off = NSSelectorFromString("_setPeerConnectionEnabled:")
        if how.preferences.responds(to: off) { how.preferences.setValue(false, forKey: "peerConnectionEnabled") }
        ends = FarFiles.ended.sink { [weak self] port in
            guard let self, ports.removeValue(forKey: port) != nil else { return }
            Task { try? await self.enclose() }
        }
    }

    /// Whether WebKit would look for it here.
    nonisolated static func isNear(_ u: URL) -> Bool {
        guard var h = u.host(percentEncoded: false)?.lowercased() else { return false }
        if h.hasSuffix(".") { h.removeLast() }
        return h == "localhost" || h.contains(":") || h.allSatisfy { $0.isASCII && ($0.isNumber || $0 == ".") }
    }
    /// Whether it is a port here that leads there.
    func leads(_ u: URL) -> Bool { u.host?.lowercased() == "localhost" && ports[Self.port(u)] != nil }
    private static func port(_ u: URL) -> Int { u.port ?? (["https", "wss"].contains(u.scheme?.lowercased()) ? 443 : 80) }

    /// Before anything is loaded, each time: the proxy may be another by now.
    func getReady() async throws {
        let now = try await FarFiles.proxy(on: host)
        if proxy !== now.process { how.websiteDataStore.proxyConfigurations = [now.way]; proxy = now.process }
        if fence == nil { try await enclose() }
    }
    /// Gets everything ready, and gives the address under which it is reached
    /// from here.
    func open(_ u: URL) async throws -> URL {
        try await getReady()
        guard Self.isNear(u), let name = u.host(percentEncoded: false)?.lowercased() else { return u }
        if leads(u) { return u }
        let isItself = ["localhost", "localhost.", "127.0.0.1", "0.0.0.0", "::1"].contains(name), port = Self.port(u)
        // Here it is `localhost`, whose certificate nobody looks at.
        guard isItself || u.scheme?.lowercased() != "https" else { throw CxSocket.Failure("the certificate of an address in numbers can't be checked from here; use its name") }
        let there = (name: isItself ? "localhost" : name, port: port)
        guard ports.count < Self.most || ports.values.contains(where: { $0 == there }) else { throw CxSocket.Failure("too many ports of \(host) are open for this page") }
        let base = try await withCheckedThrowingContinuation { c in FarFiles.forward(there.name, port, on: host) { c.resume(with: $0) } }
        guard let here = base.port else { throw CxSocket.Failure("no port") }
        if ports[here].map({ $0 == there }) != true {
            ports = ports.filter { $0.value != there }
            ports[here] = there
            try await enclose()
        }
        var c = URLComponents(url: u, resolvingAgainstBaseURL: false)
        c?.host = "localhost"; c?.port = here
        return c?.url ?? u
    }

    /// An address here as it is called there.
    func there(_ u: URL) -> URL {
        guard leads(u), let to = ports[Self.port(u)], var c = URLComponents(url: u, resolvingAgainstBaseURL: false) else { return u }
        c.host = to.name.contains(":") ? "[\(to.name)]" : to.name
        c.port = to.port == (c.scheme == "https" ? 443 : 80) ? nil : to.port
        return c.url ?? u
    }

    private static let kept = WKContentRuleListStore(url: FileManager.default.temporaryDirectory.appendingPathComponent("conterm-pages"))
    private func enclose() async throws {
        while true {
            let open = ports.keys.sorted()
            guard let new = try await Self.kept?.compileContentRuleList(forIdentifier: "far-" + open.map(String.init).joined(separator: "-"), encodedContentRuleList: Self.rules(open: open))
            else { throw CxSocket.Failure("the page can't be kept from this Mac's network") }
            // A port may have come or gone meanwhile.
            guard open == ports.keys.sorted() else { continue }
            // The new one first, so that there is no moment without any. One of the
            // same name takes the place of the old, and removing goes by the name.
            how.userContentController.add(new)
            if let fence, fence.identifier != new.identifier { how.userContentController.remove(fence) }
            fence = new
            return
        }
    }
    /// Its expressions know no alternatives, so there is a rule for each.
    nonisolated static func rules(open: [Int]) -> String {
        let start = #"^[a-z]+://([^/]*@)?"#
        let near = [#"localhost\\.?[:/]"#, #"[0-9.]+[:/]"#, #"\\["#]
        return "[" + (near.map { #"{"trigger":{"url-filter":"\#(start)\#($0)"},"action":{"type":"block"}}"# }
            + open.map { #"{"trigger":{"url-filter":"^[a-z]+://localhost:\#($0)/"},"action":{"type":"ignore-previous-rules"}}"# }).joined(separator: ",") + "]"
    }
}
