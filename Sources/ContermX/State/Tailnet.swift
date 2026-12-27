import AppKit
import CxCore

/// The user's machines on their Tailscale network, whether this one lets them
/// in, and signing in to that network. Asked for when something shows it, and
/// on a timer only while someone is signing in.
@MainActor
final class TailnetModel: ObservableObject {
    static let shared = TailnetModel()

    struct Machine: Identifiable, Equatable, Sendable {
        enum State: Sendable { case ready, closed, offline }
        var name: String
        var os: String
        var state: State
        /// Signed in as the same user as this one, and the only one of its name.
        var isOwn = false
        var id: String { name }
        var host: String { Tailscale.scheme + name }
    }

    /// How far signing in to the Tailscale built in here has come.
    enum SignIn: Equatable {
        /// This copy came without it, or an administrator turned it off.
        case missing
        case out
        /// Until there is a page to open.
        case starting
        case browser(String)
        case approval
        case signedIn
        /// Signed in, and not through yet: starting, or without a network.
        case connecting
        case ended
    }

    @Published private(set) var machines: [Machine] = []
    /// What the server here says of itself; nil until asked.
    @Published private(set) var here: Cx.TailnetInfo?
    @Published private(set) var node: Cx.NodeInfo?
    @Published private(set) var problem: String?
    @Published var asksSignOut = false
    @Published private(set) var startsAtLogin = CxService.isInstalled
    @Published private(set) var changing = false
    /// A tailnet answered, whichever way.
    @Published private(set) var isReachable = false
    private(set) var wasAsked = false
    private var looking = false
    private var following: Task<Void, Never>?
    /// Replaced by tests.
    var openPage: (URL) -> Void = { url in
        if !AppDelegate.inBackground { NSWorkspace.shared.open(url) }
    }

    init() {
        TailNode.server = CxServer.socketPath
        TailNode.program = CxServer.toolPath.map { ($0 as NSString).deletingLastPathComponent + "/cxd" }
    }

    var signIn: SignIn { node.map(Self.signIn) ?? .missing }

    nonisolated static func signIn(_ n: Cx.NodeInfo) -> SignIn {
        guard n.available else { return .missing }
        switch n.state {
        case .running: return .signedIn
        case .needsApproval: return .approval
        case .off, .starting, .needsLogin:
            if n.signingIn { return n.loginURL.map(SignIn.browser) ?? .starting }
            guard n.signedIn else { return .out }
            return n.state == .starting ? .connecting : .ended
        }
    }

    var hasApp: Bool { Tailscale.isInstalled }
    /// There is a Tailscale that others could come in through.
    var canOpen: Bool { hasApp || [.approval, .signedIn, .connecting].contains(signIn) }
    /// There is no way to other machines yet, and signing in makes one.
    var offersSignIn: Bool { wasAsked && !isReachable && [.out, .ended].contains(signIn) }

    func refresh() {
        guard !looking else { return }
        looking = true
        let path = CxServer.socketPath
        let tools = (CxServer.toolPath as NSString?)?.deletingLastPathComponent
        Task.detached {
            // With no server running nobody has to start one to be told so.
            let node = Self.ask(.init(op: .node), path)?.node
                ?? Cx.NodeInfo(available: tools.flatMap { TailNode.helper(beside: $0) } != nil && !Policy.current.forbids(.tailscale),
                               signedIn: TailNode.settings.signedIn == true, signingIn: false,
                               state: TailNode.settings.signedIn == true ? .starting : .off)
            await MainActor.run { self.take(node) }
            let status = node.signedIn || Tailscale.isInstalled ? try? Tailscale.status() : nil
            let computers = status?.computers ?? [], found = computers.filter(\.canServe)
            // Counted before those that can't be used are left out: what a
            // machine runs is what it says of itself.
            let names = Dictionary(grouping: computers) { $0.name.lowercased() }
            let quick = found.map { Machine(name: $0.name, os: $0.os, state: $0.online ? .closed : .offline, isOwn: status?.isOwn($0) == true && names[$0.name.lowercased()]?.count == 1) }
            await MainActor.run { if self.machines.isEmpty { self.machines = quick } }
            let here = Self.ask(.init(op: .server), path)?.server?.tailnet
            // It may have been started for this just now.
            let after = node.signedIn ? Self.ask(.init(op: .node), path)?.node : nil
            let open = await withTaskGroup(of: (String, Bool).self) { group in
                for m in found where m.online {
                    group.addTask { (m.name, Tailscale.answers(m)) }
                }
                return await group.reduce(into: [:]) { $0[$1.0] = $1.1 }
            }
            let all = quick.map { m in
                var m = m
                if open[m.name] == true { m.state = .ready }
                return m
            }
            await MainActor.run {
                self.looking = false
                self.wasAsked = true
                if self.isReachable != (status != nil) { self.isReachable = status != nil }
                if self.machines != all { self.machines = all }
                if let here { self.here = here }
                if let after { self.take(after) }
            }
        }
    }

    private func take(_ n: Cx.NodeInfo) {
        if node != n { node = n }
        // Begun in a terminal, it is shown here all the same.
        if n.signingIn, following == nil { follow(opening: false) }
    }

    /// Asks how the node is, for a page that shows it still on its way.
    func refreshNode() {
        let path = CxServer.socketPath
        Task.detached {
            guard let n = Self.ask(.init(op: .node), path)?.node else { return }
            await MainActor.run {
                let was = self.signIn
                self.take(n)
                if self.signIn != was, self.signIn == .signedIn { self.refresh() }
            }
        }
    }

    // MARK: Signing in

    func startSignIn() {
        problem = nil
        let path = CxServer.socketPath
        changing = true
        Task.detached {
            if let program = TailNode.program, let fd = try? CxSocket.connectOrStart(server: program, path: path) { close(fd) }
            let r = Self.ask(.init(op: .login), path)
            await MainActor.run {
                self.changing = false
                guard let r, r.ok, let n = r.node else {
                    self.problem = r?.error == "unreadable request"
                        ? "The server is from an older Conterm X. Once its shells have ended a new one takes over, and you can sign in."
                        : r?.error.map(Self.sentence) ?? "The server didn't answer."
                    return
                }
                self.node = n
                self.follow(opening: true)
            }
        }
    }

    /// Asks along until the login has ended one way or the other.
    private func follow(opening: Bool) {
        following?.cancel()
        let path = CxServer.socketPath
        following = Task { [weak self] in
            var opened: String?
            while !Task.isCancelled {
                let n = await Task.detached { Self.ask(.init(op: .node), path)?.node }.value
                guard let self, !Task.isCancelled else { return }
                guard let n else {
                    self.problem = "The server didn't answer."
                    break
                }
                if self.node != n { self.node = n }
                if opening, let page = n.loginURL, page != opened, TailNode.isLoginPage(page), let url = URL(string: page) {
                    opened = page
                    self.openPage(url)
                }
                if !n.signingIn { break }
                try? await Task.sleep(for: .milliseconds(500))
            }
            guard let self, !Task.isCancelled else { return }
            self.following = nil
            self.refresh()
            if opening, self.canOpen { AutoConnect.shared.offer() }
        }
    }

    func openPageAgain() {
        if case .browser(let page) = signIn, TailNode.isLoginPage(page), let url = URL(string: page) { openPage(url) }
    }

    func cancelSignIn() {
        var r = Cx.Request(op: .login)
        r.on = false
        leave(r)
    }
    func signOut() { leave(.init(op: .logout)) }

    private func leave(_ r: Cx.Request) {
        following?.cancel(); following = nil
        changing = true
        let path = CxServer.socketPath
        Task.detached {
            let reply = Self.ask(r, path, seconds: 30)
            await MainActor.run {
                self.changing = false
                if let n = reply?.node { self.node = n }
                self.problem = reply == nil ? "The server didn't answer."
                    : r.op == .logout && reply?.text != nil
                    ? "Signed out here, but Tailscale couldn't be told. This Mac may still be on your list of machines there." : reply?.error.map(Self.sentence)
                if r.op == .logout { self.machines = []; self.isReachable = false }
                self.refresh()
            }
        }
    }

    /// What the server says, as the interface says it.
    nonisolated static func sentence(_ s: String) -> String {
        guard let first = s.first else { return s }
        return first.uppercased() + s.dropFirst() + (s.hasSuffix(".") ? "" : ".")
    }

    // MARK: This machine

    func setOpen(_ on: Bool) {
        guard CxServer.start() else { return }
        var r = Cx.Request(op: .tailnet)
        r.on = on
        // Who else was let in from the command line stays let in.
        change(r)
    }

    func setStartsAtLogin(_ on: Bool) {
        guard let tool = CxServer.toolPath else { return }
        let server = (tool as NSString).deletingLastPathComponent + "/cxd"
        changing = true
        Task.detached {
            let r = Result { try on ? CxService.install(server: server) : CxService.uninstall() }
            await MainActor.run {
                self.changing = false
                self.startsAtLogin = CxService.isInstalled
                if case .failure(let e) = r { self.problem = "\(e)" } else { self.problem = nil }
            }
        }
    }

    private func change(_ r: Cx.Request) {
        changing = true
        let path = CxServer.socketPath
        Task.detached {
            let reply = Self.ask(r, path)
            await MainActor.run {
                self.changing = false
                self.here = reply?.server?.tailnet ?? self.here
                self.problem = reply.map { $0.ok ? nil : $0.error } ?? "The server didn't answer."
            }
        }
    }

    private nonisolated static func ask(_ r: Cx.Request, _ path: String, seconds: Int32 = 10) -> Cx.Reply? {
        guard let fd = (try? CxSocket.connect(path)) ?? nil else { return nil }
        defer { close(fd) }
        return try? CxSocket.call(fd, r, timeoutMS: seconds * 1000)
    }
}
