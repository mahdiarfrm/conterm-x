import AppKit
import Combine
import CxCore
import Network

/// The user's machines on their Tailscale network, whether this one lets them
/// in, and signing in to that network. The machines are asked for when something
/// shows them; whether the network is there is followed all the time.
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
        var lastSeen: Date?
        var id: String { name }
        var host: String { Tailscale.scheme + name }
        var says: String {
            switch state {
            case .ready: "Ready."
            case .closed: "Online, but not open to you. Turn on “Open to my devices” there."
            case .offline: lastSeen.map { "Offline. Last seen \($0.formatted(.relative(presentation: .named)))." } ?? "Offline."
            }
        }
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

    /// How this Mac stands on the network, by whichever Tailscale it uses.
    enum Link: Equatable {
        /// There is no Tailscale here, and nobody has signed in.
        case none
        case connected, connecting
        /// Of the installed one.
        case off, signedOut
        /// Of the one built in here.
        case approval, ended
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
    /// Why it didn't.
    @Published private(set) var down: Tailscale.Down?
    @Published private(set) var wasAsked = false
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
    var link: Link { wasAsked ? Self.link(signIn, hasApp: hasApp, isReachable: isReachable, down: down) : hasApp ? .connecting : .none }

    nonisolated static func link(_ s: SignIn, hasApp: Bool, isReachable: Bool, down: Tailscale.Down?) -> Link {
        // Either of the two will do.
        if isReachable { return .connected }
        switch s {
        case .starting, .browser, .signedIn, .connecting: return .connecting
        case .approval: return .approval
        case .ended: return .ended
        case .missing, .out:
            guard hasApp else { return .none }
            return switch down {
            case .signedOut: .signedOut
            case .unapproved: .approval
            case .starting: .connecting
            case .off, nil: .off
            }
        }
    }

    /// There is no way to other machines yet, and signing in makes one.
    var offersSignIn: Bool { wasAsked && !isReachable && [.out, .ended].contains(signIn) }

    func refresh() {
        guard !looking else { return }
        looking = true
        let path = CxServer.socketPath
        let tools = (CxServer.toolPath as NSString?)?.deletingLastPathComponent
        Task.detached {
            let node = Self.askNode(path, tools)
            await MainActor.run { self.take(node) }
            let (status, down) = Self.network(node)
            let computers = status?.computers ?? [], found = computers.filter(\.canServe)
            // Counted before those that can't be used are left out: what a
            // machine runs is what it says of itself.
            let names = Dictionary(grouping: computers) { $0.name.lowercased() }
            let quick = found.map { Machine(name: $0.name, os: $0.os, state: $0.online ? .closed : .offline, isOwn: status?.isOwn($0) == true && names[$0.name.lowercased()]?.count == 1, lastSeen: $0.lastSeen) }
            await MainActor.run { if self.machines.isEmpty { self.machines = quick } }
            let here = Self.ask(.init(op: .server), path)?.server?.tailnet
            // It may have been started for this just now.
            let after = node.signedIn ? Self.ask(.init(op: .node), path)?.node : nil
            let open = await withTaskGroup(of: (String, Bool).self) { group in
                for m in found {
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
                self.take(status, down)
                if self.machines != all { self.machines = all }
                if let here { self.here = here }
                if let after { self.take(after) }
            }
        }
    }

    private nonisolated static func askNode(_ path: String, _ tools: String?) -> Cx.NodeInfo {
        // With no server running nobody has to start one to be told so.
        ask(.init(op: .node), path)?.node
            ?? Cx.NodeInfo(available: tools.flatMap { TailNode.helper(beside: $0) } != nil && !Policy.current.forbids(.tailscale),
                           signedIn: TailNode.settings.signedIn == true, signingIn: false,
                           state: TailNode.settings.signedIn == true ? .starting : .off, insideVPN: TailNode.settings.insideVPN == true)
    }
    private nonisolated static func network(_ node: Cx.NodeInfo) -> (Tailscale.Status?, Tailscale.Down?) {
        guard node.signedIn || Tailscale.isInstalled else { return (nil, nil) }
        do { return (try Tailscale.status(), nil) } catch { return (nil, error as? Tailscale.Down) }
    }
    private func take(_ status: Tailscale.Status?, _ why: Tailscale.Down?) {
        if !wasAsked { wasAsked = true }
        if isReachable != (status != nil) {
            isReachable = status != nil
            // It was about getting there.
            if isReachable { problem = nil }
        }
        if down != why { down = why }
    }

    // MARK: Whether the network is there

    private var watches: Set<AnyCancellable> = []
    private let paths = NWPathMonitor()
    private let pathChanged = PassthroughSubject<Void, Never>()

    /// Tailscale tells nobody that it was turned off. Its network interface goes
    /// with it, which the system does tell; the minutes are for all else, such
    /// as a sign-in that has ended.
    func follow() {
        paths.pathUpdateHandler = { [weak self] _ in MainActor.assumeIsolated { self?.pathChanged.send() } }
        paths.start(queue: .main)
        let center = NotificationCenter.default
        Publishers.MergeMany(
            pathChanged.eraseToAnyPublisher(),
            center.publisher(for: NSApplication.didBecomeActiveNotification).map { _ in }.eraseToAnyPublisher(),
            // Out of sight nothing was asked.
            center.publisher(for: NSWindow.didChangeOcclusionStateNotification).map { _ in }.eraseToAnyPublisher(),
            NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification).map { _ in }.eraseToAnyPublisher(),
            Timer.publish(every: 60, tolerance: 10, on: .main, in: .common).autoconnect().map { _ in }.eraseToAnyPublisher())
            // One change of the network is several here, and takes a moment.
            .debounce(for: .seconds(1), scheduler: DispatchQueue.main)
            .sink { [weak self] in self?.look() }
            .store(in: &watches)
    }

    /// Asks only for the network, and for the machines on it once it has come
    /// or gone. Not for a window that can't be seen, but once in any case: what
    /// isn't known is no better than what is off.
    private func look() {
        guard !looking, !isTurningOn, !wasAsked || (NSApp.delegate as? AppDelegate)?.allWindows.contains(where: { $0.window.occlusionState.contains(.visible) }) == true else { return }
        looking = true
        let path = CxServer.socketPath, tools = (CxServer.toolPath as NSString?)?.deletingLastPathComponent
        Task.detached {
            let node = Self.askNode(path, tools), (status, down) = Self.network(node)
            await MainActor.run {
                let was = self.wasAsked ? self.link : nil
                self.looking = false
                self.take(node)
                self.take(status, down)
                if self.link != was { self.refresh() }
            }
        }
    }

    @Published private(set) var isTurningOn = false
    /// Where the Mac's Tailscale app is, if that is what this one uses.
    private static let app = URL(fileURLWithPath: "/Applications/Tailscale.app")
    static var hasMacApp: Bool { FileManager.default.fileExists(atPath: app.path) }

    /// Turns on the installed Tailscale. Its app is started for it, without
    /// coming to the front: after a restart it may not be running.
    func turnOn() {
        guard !isTurningOn else { return }
        isTurningOn = true
        problem = nil
        Task {
            if Self.hasMacApp, !AppDelegate.inBackground {
                let how = NSWorkspace.OpenConfiguration()
                how.activates = false
                _ = try? await NSWorkspace.shared.openApplication(at: Self.app, configuration: how)
            }
            let said: String? = await Task.detached {
                var last: String?
                // The app takes some seconds to be there for the command.
                for _ in 0..<8 {
                    do {
                        do { _ = try Tailscale.installed(); return nil }
                        catch Tailscale.Down.signedOut { return nil }
                        catch Tailscale.Down.unapproved { return nil }
                        catch { try Tailscale.turnOn() }
                    } catch { last = "\(error)" }
                    try? await Task.sleep(for: .seconds(1))
                }
                return last ?? "Tailscale didn't connect"
            }.value
            isTurningOn = false
            problem = said.map(Self.sentence)
            refresh()
        }
    }

    /// To sign in there: it has its own page for that.
    func openApp() {
        if !AppDelegate.inBackground { NSWorkspace.shared.openApplication(at: Self.app, configuration: .init()) }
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

    func setInsideVPN(_ on: Bool) {
        guard CxServer.start() else { return }
        var r = Cx.Request(op: .node)
        r.insideVPN = on
        changing = true
        let path = CxServer.socketPath
        Task.detached {
            let reply = Self.ask(r, path)
            await MainActor.run {
                self.changing = false
                if let n = reply?.node { self.node = n }
                self.problem = reply == nil ? "The server didn't answer." : reply?.error.map(Self.sentence)
                    ?? (reply?.node?.insideVPN == nil ? "The server is from an older Conterm X. Once its shells have ended a new one takes over, and you can change this." : nil)
            }
            // It connects anew, a moment after it has answered.
            try? await Task.sleep(for: .seconds(1))
            await MainActor.run { self.refreshNode() }
        }
    }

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
