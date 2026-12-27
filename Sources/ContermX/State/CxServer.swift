import CxCore
import Foundation

/// The app's side of `cxd`, the server that owns every pane's shell.
///
/// A pane's surface runs `cx attach <pane id>` rather than a shell, so the
/// app only ever displays one. Quitting or crashing drops the connection and
/// nothing else; the next launch attaches to the same IDs.
@MainActor
enum CxServer {
    /// nil when the tools are not bundled (unit tests, a bare `swift run`):
    /// panes then run their shells directly, as Conterm does.
    static let toolPath: String? = {
        let dir = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers").path
        let cx = dir + "/cx"
        return FileManager.default.isExecutableFile(atPath: cx)
            && FileManager.default.isExecutableFile(atPath: dir + "/cxd") ? cx : nil
    }()

    /// An instance with its own state home gets its own server too.
    static let socketPath: String = InstanceState.home == NSHomeDirectory()
        ? CxSocket.path : InstanceState.configPath("cx.sock")

    static func attachCommand(for pane: UUID, on host: String? = nil, cwd: String? = nil) -> String? {
        toolPath.map { attachCommand(tool: $0, pane: pane, host: host, cwd: cwd) }
    }

    /// `cwd` is for a shell on another machine. Here the surface's own
    /// directory says it.
    static func attachCommand(tool: String, pane: UUID, host: String?, cwd: String?) -> String {
        var words = [shellQuote(tool)]
        if let host { words += ["-S", shellQuote(host)] }
        words += ["attach", pane.uuidString]
        if host != nil {
            // Or the pane would close before its error could be read.
            words.append("--retry")
            if let cwd, !cwd.isEmpty { words += ["--cwd", shellQuote(cwd)] }
        }
        return words.joined(separator: " ")
    }

    /// Brings the server up, for reading its sessions before any pane has
    /// started it. False when there is none to have.
    static func start() -> Bool {
        guard let toolPath else { return false }
        let server = (toolPath as NSString).deletingLastPathComponent + "/cxd"
        do { close(try CxSocket.connectOrStart(server: server, path: socketPath)); return true }
        catch { clog("conterm: \(error)"); return false }
    }

    /// nil when the server can't be asked.
    static func sessions() -> [Cx.SessionInfo]? {
        guard toolPath != nil, let r = call(.init(op: .sessions)), r.ok else { return nil }
        return r.sessions
    }

    /// One session with its layout.
    static func session(_ id: String) -> Cx.SessionInfo? {
        call(.init(op: .session, id: id))?.sessions?.first
    }

    /// nil when the server can't be asked.
    static func panes() -> [Cx.PaneInfo]? {
        guard toolPath != nil else { return nil }
        return call(.init(op: .list))?.panes
    }

    /// nil when it wasn't taken. The reply has what the layout lacks.
    static func put(_ s: Cx.SessionInfo, from window: String? = nil) -> Cx.Reply? {
        var r = Cx.Request(op: .put)
        r.window = window
        r.session = s
        return call(r, timeoutMS: 2000).flatMap { $0.ok ? $0 : nil }
    }

    static func rename(_ id: String, _ label: String?) {
        var r = Cx.Request(op: .rename, id: id)
        r.label = label
        _ = call(r)
    }

    /// End a session: its shells, `panes` besides, and the record.
    static func end(_ id: String, panes: [String] = []) {
        guard toolPath != nil else { return }
        var r = Cx.Request(op: .end, id: id)
        r.panes = panes
        _ = call(r)
    }

    /// Forget a session whose shells have all exited. One that another copy
    /// of the app has taken over is still running, and stays.
    static func forgetIfDead(_ id: String) {
        guard toolPath != nil else { return }
        var r = Cx.Request(op: .end, id: id)
        r.onlyIfDead = true
        _ = call(r)
    }

    /// Whether attaching brings the pane back as it was: the server has its
    /// shell, or has kept its history from before a restart.
    static func isLive(_ pane: UUID) -> Bool {
        guard toolPath != nil else { return false }
        guard let r = call(.init(op: .list)) else { return false }
        return (r.panes ?? []).contains { $0.id == pane.uuidString } || r.saved?.contains(pane.uuidString) == true
    }

    /// End a pane's shell. For an explicit close only; quitting just detaches.
    static func kill(_ pane: UUID) {
        guard toolPath != nil else { return }
        _ = call(.init(op: .kill, id: pane.uuidString))
        layoutChanged()
    }

    /// Saves the layout soon after panes open or close. The shells survive a
    /// crash, so the record of which pane showed which must survive it too.
    static var saveLayout: (() -> Void)?
    private static var pendingSave: DispatchWorkItem?

    static func layoutChanged() {
        guard toolPath != nil else { return }
        pendingSave?.cancel()
        let work = DispatchWorkItem { MainActor.assumeIsolated { saveLayout?() } }
        pendingSave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    /// For a request that may take as long as a block's program does.
    static func send(_ request: Cx.Request, then: @escaping @MainActor (Result<Cx.Reply, any Error>) -> Void) {
        let path = socketPath
        Task.detached(priority: .userInitiated) {
            let r = Result {
                guard let fd = try CxSocket.connect(path) else { throw CxSocket.Failure("The server isn't running") }
                defer { close(fd) }
                return try CxSocket.call(fd, request, timeoutMS: 15_000)
            }
            await MainActor.run { then(r) }
        }
    }

    private static func call(_ request: Cx.Request, timeoutMS: Int32 = 500) -> Cx.Reply? {
        guard let fd = try? CxSocket.connect(socketPath) else { return nil }
        defer { close(fd) }
        return try? CxSocket.call(fd, request, timeoutMS: timeoutMS)
    }
}
