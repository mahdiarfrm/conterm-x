import AppKit
import Foundation

/// Claude Code sessions running OUTSIDE Conterm X's panes — `claude
/// --bg` background agents, listed via `claude agents --json`. Fetched
/// lazily when an agent-center surface shows (15 s cache); resuming
/// one opens a pane running `claude --resume <sessionId>` in the
/// session's own directory, which is how a headless agent becomes a
/// visible one.
@MainActor
final class BackgroundAgents: ObservableObject {
    static let shared = BackgroundAgents()

    nonisolated static let claudePath = locateTool("claude")

    struct Session: Identifiable, Equatable {
        let id: String          // full sessionId (what --resume takes)
        /// Short id — what `claude stop <id>` / `claude attach <id>` take.
        let shortID: String
        let name: String
        let cwd: String
        /// blocked / busy / idle — as reported by the CLI.
        let state: String
    }

    @Published private(set) var sessions: [Session] = []
    private var fetchedAt: Date?
    private var loading = false

    private init() {}

    func refresh(force: Bool = false) {
        guard Self.claudePath != nil, !loading else { return }
        // The claude CLI is a node binary — spawning it is not free,
        // so listings stay well apart even while a roster ticks at
        // 2 s, and never happen while the app is in the background.
        guard force || (NSApp?.isActive ?? true) else { return }
        if !force, let at = fetchedAt,
           Date().timeIntervalSince(at) < 30 { return }
        loading = true
        let claude = Self.claudePath!
        Task.detached(priority: .utility) {
            let out = runTool(claude, ["agents", "--json"])
            let parsed = out.flatMap(Self.parse) ?? []
            await MainActor.run {
                self.loading = false
                self.fetchedAt = Date()
                if self.sessions != parsed { self.sessions = parsed }
            }
        }
    }

    /// Resume in a new tab; the session leaves the background list on
    /// the next refresh (it becomes interactive), so drop it eagerly.
    func resume(_ session: Session, in state: AppState) {
        sessions.removeAll { $0.id == session.id }
        state.openTabRunning(command: "claude --resume \(session.id)",
                             title: session.name, in: session.cwd)
    }

    /// Stop a background session via `claude stop <shortID>` — the
    /// CLI's documented control (agent view's Ctrl+X). The session's
    /// process ends and it leaves the default `agents --json` listing;
    /// the conversation is kept and stays resumable via
    /// `claude --resume`. Dropped eagerly so the row leaves the roster
    /// without waiting a refresh.
    func remove(_ session: Session) {
        sessions.removeAll { $0.id == session.id }
        guard let claude = Self.claudePath else { return }
        let short = session.shortID
        guard !short.isEmpty, short.range(
            of: "^[A-Za-z0-9-]+$", options: .regularExpression) != nil
        else { return }
        Task.detached(priority: .utility) {
            _ = runTool(claude, ["stop", short])
        }
    }

    /// `claude agents --json`: array of sessions; interactive ones are
    /// already panes somewhere, so only true background entries count.
    nonisolated static func parse(_ out: String) -> [Session]? {
        guard let data = out.data(using: .utf8),
              let arr = (try? JSONSerialization.jsonObject(with: data))
                as? [[String: Any]] else { return nil }
        return arr.compactMap { obj in
            guard (obj["kind"] as? String) == "background",
                  let sid = obj["sessionId"] as? String, !sid.isEmpty
            else { return nil }
            return Session(id: sid,
                           shortID: (obj["id"] as? String)
                               ?? String(sid.prefix(8)),
                           name: (obj["name"] as? String) ?? "Background agent",
                           cwd: (obj["cwd"] as? String) ?? InstanceState.userHome,
                           state: (obj["state"] as? String)
                               ?? (obj["status"] as? String) ?? "")
        }
    }
}

/// Locate a CLI tool that GUI apps can't find via PATH (Homebrew, Docker
/// Desktop, and Nix all install outside the default GUI environment).
func locateTool(_ name: String) -> String? {
    let home = InstanceState.userHome
    // A staged home's own tools come first, so it can stand in for
    // the tools it describes.
    let staged = InstanceState.stagedUserHome ? ["\(home)/.local/bin/\(name)"] : []
    let candidates = staged + [
        "/opt/homebrew/bin/\(name)",
        "/usr/local/bin/\(name)",
        "/usr/bin/\(name)",
        // Native installers (claude, uv-style tools) land here.
        "\(home)/.local/bin/\(name)",
        "\(home)/bin/\(name)",
        "\(home)/.docker/bin/\(name)",
        "/run/current-system/sw/bin/\(name)",
    ]
    return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
}

/// Run a tool to completion off the main thread; nil on launch failure or
/// non-zero exit so callers fall back to "nothing to show".
nonisolated func runTool(_ path: String, _ args: [String]) -> String? {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let out = Pipe()
    p.standardOutput = out
    p.standardError = Pipe()
    do { try p.run() } catch { return nil }
    let data = out.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    guard p.terminationStatus == 0 else { return nil }
    return String(data: data, encoding: .utf8)
}
