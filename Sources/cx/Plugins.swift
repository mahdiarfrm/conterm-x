import CxCore
import Foundation

/// Plugins: Lua files that draw their own screen with `cx.ui`. One runs in an
/// ordinary pane, so it is seen wherever the pane is.
struct Plugin: Encodable {
    var name: String, path: String
    /// It came with Conterm X.
    var included: Bool
    /// The installed plugin it belongs to.
    var from: String?

    static var folder: String { (CxConfig.path as NSString).deletingLastPathComponent + "/plugins" }
    private static var includedFolder: String { (CxTools.directory as NSString).deletingLastPathComponent + "/Resources/plugins" }

    /// The user's first; one of theirs replaces one of the same name. Those
    /// that were installed replace none.
    static func all() -> [Plugin] {
        var out: [Plugin] = []
        func add(_ files: [(name: String, path: String)], included: Bool = false, from: String? = nil) {
            for f in files where !out.contains(where: { $0.name == f.name }) {
                out.append(.init(name: f.name, path: f.path, included: included, from: from))
            }
        }
        add(PluginFiles.list(folder, programs: false))
        add(PluginFiles.list(includedFolder, programs: false), included: true)
        for p in InstalledPlugin.all { add(p.files("plugins"), from: p.name) }
        return out
    }

    /// What `plugin run` was given: a name, or a file if it looks like one.
    static func path(_ s: String) -> String {
        if s.contains("/") || s.hasSuffix(".lua") {
            let p = URL(fileURLWithPath: (s as NSString).expandingTildeInPath).standardizedFileURL.path
            guard access(p, R_OK) == 0 else { fail("cannot read \(s)", 2) }
            return p
        }
        let all = all()
        guard let p = all.first(where: { $0.name == s }) else {
            fail("there is no plugin “\(s)”" + (all.isEmpty ? "" : "; there are \(all.map(\.name).joined(separator: ", "))"), 2)
        }
        return p.path
    }
}

/// `cx plugin`.
func plugin(_ words: [String]) throws {
    if try pluginStore(words) { return }
    switch words.first {
    case "list":
        let all = Plugin.all()
        if words.contains("--json") { return try printJSON(all) }
        for p in all { print("\(p.name)  \(p.included ? "included  " : "")\(p.path)") }
        if !all.contains(where: { !$0.included }) { print("Yours go into \(Plugin.folder)") }
    case "run":
        guard words.count > 1 else { fail("plugin run needs a name or a file", 64) }
        if let host { fail("run it there: cx -S \(host) split PANE -- cx plugin run \(words[1])", 64) }
        let path = Plugin.path(words[1]), rest = Array(words.dropFirst(2))
        // By name it is found again after an update too.
        PluginScreen.shared.resume = ["cx", "plugin", "run", words[1].contains("/") || words[1].hasSuffix(".lua") ? path : words[1]] + rest
        do {
            let status = try LuaEngine().run(file: path, arguments: rest)
            fflush(stdout); exit(status)
        } catch let e as LuaFailure {
            // It may quote what the plugin was reading.
            fflush(stdout)
            fail(e.text.split(separator: "\n").map { TextCells.cells(of: $0, limit: 2000).map(\.text).joined() }.joined(separator: "\n"))
        }
    default: fail("plugin run <name or file.lua> [argument]... | list | new | install | update | remove | show", 64)
    }
}
