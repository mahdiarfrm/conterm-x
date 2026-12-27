import CxCore
import Foundation

/// The plugins on this Mac. `cx plugin` installs, updates and removes them, as
/// it does for whoever types it; the app only asks what the user allows.
@MainActor
final class PluginsModel: ObservableObject {
    static let shared = PluginsModel()

    @Published private(set) var installed: [InstalledPlugin] = []
    /// Looked at, and waiting for the user to allow what it asks for.
    @Published private(set) var offer: Offer?
    @Published private(set) var doing: String?
    @Published private(set) var problem: String?
    /// What the last step came to, when there is nothing to see of it.
    @Published private(set) var note: String?

    struct Offer: Equatable {
        /// As it was typed, or the name of an installed one.
        var from: String
        var path: String?
        var plugin: PluginOffer
        var isUpdate: Bool { plugin.has != nil }
    }

    /// Why there can be none: an administrator may have turned them off.
    var refusal: String? { Policy.current.refusal(.plugins) }

    func refresh() {
        let all = InstalledPlugin.all
        if all != installed { installed = all }
    }

    func look(at address: String, path: String? = nil) {
        work("Looking") { [self] in
            let found: PluginOffer = try await cx(["look", address, "--json"] + (path.map { ["--path", $0] } ?? []))
            offer = .init(from: address, path: path, plugin: found)
        }
    }

    /// Goes ahead by itself when there is nothing new to allow.
    func update(_ p: InstalledPlugin) {
        work("Looking for an update") { [self] in
            let found: PluginOffer = try await cx(["look", p.name, "--json"])
            guard found.isNew else { return note = "\(p.name) is up to date." }
            let new = Offer(from: p.name, plugin: found)
            if found.asks.isEmpty { try await install(new) } else { offer = new }
        }
    }

    func accept() {
        guard let o = offer else { return }
        work(o.isUpdate ? "Updating" : "Installing") { [self] in
            try await install(o)
            offer = nil
        }
    }
    func decline() { offer = nil }

    /// Exactly what the user was shown: another commit, or one that needs more,
    /// is refused.
    private func install(_ o: Offer) async throws {
        let needs = o.plugin.needs.map(\.rawValue).joined(separator: ",")
        try await run([o.isUpdate ? "update" : "install", o.from, "--commit", o.plugin.commit, "--json"]
            + (needs.isEmpty ? [] : ["--allow", needs]) + (o.path.map { ["--path", $0] } ?? []))
        note = "\(o.plugin.name) is \(o.isUpdate ? "up to date" : "installed")."
        // Its blocks can be opened from now on.
        BlockModel.learnTypes(of: nil)
    }

    func remove(_ p: InstalledPlugin) {
        work("Removing") { [self] in
            try await run(["remove", p.name])
            BlockModel.learnTypes(of: nil)
        }
    }

    // MARK: cx

    private func work(_ what: String, _ body: @escaping () async throws -> Void) {
        guard doing == nil else { return }
        doing = what
        (problem, note) = (nil, nil)
        Task {
            do { try await body() } catch { problem = "\(error)" }
            doing = nil
            refresh()
        }
    }

    private func cx<T: Decodable>(_ words: [String]) async throws -> T {
        try JSONDecoder().decode(T.self, from: try await run(words))
    }

    @discardableResult
    private func run(_ words: [String]) async throws -> Data {
        guard let tool = CxServer.toolPath else { throw CxSocket.Failure("cx is not beside the app") }
        let socket = CxServer.socketPath
        return try await Task.detached(priority: .userInitiated) {
            let p = Process(), out = Pipe(), errors = Pipe()
            p.executableURL = URL(fileURLWithPath: tool)
            p.arguments = ["plugin"] + words
            var env = ProcessInfo.processInfo.environment
            env["CX_SOCKET"] = socket
            env["HOME"] = InstanceState.home
            // Nobody is there to type a password. Without one git says so.
            env["GIT_TERMINAL_PROMPT"] = "0"
            env["GIT_SSH_COMMAND"] = "ssh -o BatchMode=yes"
            p.environment = env
            p.standardInput = FileHandle.nullDevice
            p.standardOutput = out
            p.standardError = errors
            try p.run()
            // Both at once, or one that fills up would hold up the other.
            async let said = Task.detached { errors.fileHandleForReading.readDataToEndOfFile() }.value
            let d = out.fileHandleForReading.readDataToEndOfFile()
            let why = String(decoding: await said, as: UTF8.self)
            p.waitUntilExit()
            guard p.terminationStatus == 0 else { throw CxSocket.Failure(Self.reason(why)) }
            return d
        }.value
    }

    /// The last line is what `cx` itself says; what is before it is git's.
    nonisolated static func reason(_ said: String) -> String {
        let last = said.split(separator: "\n").last.map(String.init) ?? "It ended without saying why"
        let text = last.hasPrefix("cx: ") ? String(last.dropFirst(4)) : last
        return text.prefix(1).uppercased() + text.dropFirst()
    }
}
