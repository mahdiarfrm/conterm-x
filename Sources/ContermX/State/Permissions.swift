import AppKit
import CxCore

/// What macOS lets the shells do, as the server finds it.
@MainActor
final class Permissions: ObservableObject {
    static let shared = Permissions()
    @Published private(set) var access: Cx.Access?
    /// The server is of before 0.22 and can't tell.
    @Published private(set) var isUnknown = false
    private var watch: Task<Void, Never>?

    /// While they are looked at: System Settings tells nobody of a change.
    func start() {
        guard watch == nil else { return }
        watch = Task {
            while !Task.isCancelled {
                look()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func stop() {
        watch?.cancel()
        watch = nil
    }

    private func look() {
        CxServer.tell(.init(op: .access)) { [self] r in
            isUnknown = r?.access == nil
            if access != r?.access { access = r?.access }
        }
    }

    /// The program to allow, for the user to drag.
    var program: URL? {
        access.map { URL(fileURLWithPath: $0.program) } ?? CxServer.toolPath.map {
            URL(fileURLWithPath: $0).deletingLastPathComponent().appendingPathComponent("cxd")
        }
    }

    enum Pane: String {
        case files = "com.apple.preference.security?Privacy_AllFiles"
        case screen = "com.apple.preference.security?Privacy_ScreenCapture"
        case notifications = "com.apple.Notifications-Settings.extension"

        @MainActor func open() { URL(string: "x-apple.systempreferences:" + rawValue).map { _ = NSWorkspace.shared.open($0) } }
    }
}
