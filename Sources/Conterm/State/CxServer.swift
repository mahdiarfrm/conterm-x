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

    static func attachCommand(for pane: UUID) -> String? {
        toolPath.map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "' attach \(pane.uuidString)" }
    }

    /// Whether the server still holds this pane's shell.
    static func isLive(_ pane: UUID) -> Bool {
        guard toolPath != nil else { return false }
        return call(.init(op: .list))?.panes?.contains { $0.id == pane.uuidString } ?? false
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

    private static func call(_ request: Cx.Request) -> Cx.Reply? {
        guard let fd = try? CxSocket.connect(socketPath) else { return nil }
        defer { close(fd) }
        return try? CxSocket.call(fd, request, timeoutMS: 500)
    }
}
