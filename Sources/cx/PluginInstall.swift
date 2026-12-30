import CxCore
import Foundation

/// `cx plugin install`, `update`, `remove`, `show` and `new`. A plugin is a
/// folder in a git repository. What is kept of it is one commit, without the
/// repository, so that nothing in it changes until the user updates it.
enum PluginStore {
    struct Asked {
        var from: String, ref: String?, folder: String?, allow: Set<PluginNeed>?
        /// The one that was looked at. With another nothing is installed.
        var commit: String?
    }

    /// The address that git is given. Only ways that show who answers.
    static func address(_ s: String) throws -> String {
        if s.hasPrefix("/") || s.hasPrefix("~") || s.hasPrefix(".") {
            return URL(fileURLWithPath: (s as NSString).expandingTildeInPath).standardizedFileURL.path
        }
        if s.hasPrefix("https://") || s.hasPrefix("ssh://") || s.hasPrefix("file:///") {
            if let u = URLComponents(string: s), u.password != nil || s.hasPrefix("https://") && u.user != nil {
                throw BlockFailure("leave the password out of the address; git asks for it or takes it from its credential helper")
            }
            return s
        }
        // git@host:path
        if s.range(of: #"^[A-Za-z0-9._-]+@[A-Za-z0-9.-]+:[^:]+$"#, options: .regularExpression) != nil { return s }
        if s.range(of: #"^[a-z0-9-]+(\.[a-z0-9-]+)+/[^:]+$"#, options: .regularExpression) != nil { return "https://" + s }
        throw BlockFailure("“\(s)” is no address of a repository; write https://…, git@host:path or a folder")
    }

    @discardableResult
    private static func git(_ words: [String], quiet: Bool = false) throws -> String {
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/env")
        // Nothing of what is fetched is to run, whatever the repository says.
        p.arguments = ["git", "-c", "core.hooksPath=/dev/null", "-c", "protocol.ext.allow=never", "-c", "advice.detachedHead=false"] + words
        p.standardOutput = out
        if quiet { p.standardError = FileHandle.nullDevice }
        try p.run()
        let d = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            throw BlockFailure(p.terminationStatus == 127 ? "git is not installed" : "git could not do it")
        }
        return String(decoding: d, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// One that was fetched and looked through, not yet in its place.
    private struct Fetched { var temporary: String, root: String, manifest: PluginManifest, needs: Set<PluginNeed>, commit: String }

    private static func fetch(_ from: String, ref: String?, folder: String?) throws -> Fetched {
        if let ref, ref.hasPrefix("-") { throw BlockFailure("“\(ref)” is no branch or tag") }
        if let folder, folder.hasPrefix("/") || folder.split(separator: "/").contains("..") { throw BlockFailure("--path is a folder inside of the repository") }
        let fm = FileManager.default, temporary = InstalledPlugin.home + "/.new-" + UUID().uuidString
        try fm.createDirectory(atPath: InstalledPlugin.home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        do {
            // A folder of this machine is taken over the same way as any other,
            // or --depth would not count.
            let url = from.hasPrefix("/") ? "file://" + (from.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? from) : from
            try git(["clone", "--quiet", "--depth", "1", "--no-tags", "--no-recurse-submodules"] + (ref.map { ["--branch", $0] } ?? []) + ["--", url, temporary])
            let commit = try git(["-C", temporary, "rev-parse", "HEAD"])
            try fm.removeItem(atPath: temporary + "/.git")
            let root = temporary + (folder.map { "/" + $0 } ?? "")
            // A link could lead to a file that the plugin may not read.
            var step = temporary
            for s in (folder ?? "").split(separator: "/") {
                step += "/" + s
                if (try? fm.attributesOfItem(atPath: step))?[.type] as? FileAttributeType == .typeSymbolicLink { throw BlockFailure("\(s) is a symbolic link, which a plugin may not have") }
            }
            for case let f as String in fm.enumerator(atPath: root) ?? .init() {
                if try fm.attributesOfItem(atPath: root + "/" + f)[.type] as? FileAttributeType == .typeSymbolicLink {
                    throw BlockFailure("\(f) is a symbolic link, which a plugin may not have")
                }
            }
            let m = try PluginManifest.read(root), needs = try m.asks()
            let blocks = PluginFiles.list(root + "/blocks", programs: true), screens = PluginFiles.list(root + "/plugins", programs: false)
            guard !blocks.isEmpty || !screens.isEmpty else { throw BlockFailure("there is nothing in it: blocks go into blocks/, screens into plugins/") }
            if let p = blocks.first(where: { !$0.path.hasSuffix(".lua") }), !needs.contains(.run) {
                throw BlockFailure("\(p.name) is a program, which can do anything, so plugin.json must say that it needs run")
            }
            if let b = blocks.first(where: { !BlockContract.isName($0.name) }) { throw BlockFailure("“\(b.name)” can't be a type of block: use small letters, digits, - and _") }
            return .init(temporary: temporary, root: root, manifest: m, needs: needs, commit: commit)
        } catch { try? fm.removeItem(atPath: temporary); throw error }
    }

    /// What there is of a kind, the user's own, those that come with Conterm X
    /// and those of plugins, apart from the one of this name.
    private static func names(_ kind: String, besides plugin: String) -> [String] {
        let config = (CxConfig.path as NSString).deletingLastPathComponent, ours = (CxTools.directory as NSString).deletingLastPathComponent + "/Resources"
        let isBlocks = kind == "blocks", others = InstalledPlugin.all.filter { $0.name != plugin }
        return (PluginFiles.list(config + "/" + kind, programs: isBlocks) + PluginFiles.list(ours + "/" + kind, programs: isBlocks)
            + others.flatMap { $0.files(kind) }).map(\.name) + (isBlocks ? ["terminal"] : [])
    }
    /// One that is there already would hide it.
    private static func taken(_ f: Fetched) -> String? {
        for (kind, one) in [("blocks", "block"), ("plugins", "plugin")] {
            let there = names(kind, besides: f.manifest.name)
            if let n = PluginFiles.list(f.root + "/" + kind, programs: kind == "blocks").first(where: { there.contains($0.name) }) {
                return "there is a \(one) named \(n.name) already"
            }
        }
        return nil
    }

    private static func ask(_ f: Fetched, had: Set<PluginNeed>?, allow: Set<PluginNeed>?) throws {
        let new = PluginNeed.allCases.filter { f.needs.contains($0) && had?.contains($0) != true }
        guard !new.isEmpty else { return }
        if let allow {
            let missing = new.filter { !allow.contains($0) }
            guard missing.isEmpty else { throw BlockFailure("\(f.manifest.name) needs more than --allow gives: \(missing.map(\.rawValue).joined(separator: ", "))") }
            return
        }
        FileHandle.standardError.write(Data(("\(f.manifest.name) \(had == nil ? "asks" : "now also asks") to\n"
            + new.map { "  \($0.rawValue.padding(toLength: 6, withPad: " ", startingAt: 0))\($0.about)\n" }.joined()).utf8))
        guard isatty(STDIN_FILENO) == 1 else { throw BlockFailure("nobody is here to allow it; add --allow \(new.map(\.rawValue).joined(separator: ","))") }
        FileHandle.standardError.write(Data("Allow it? [y/N] ".utf8))
        guard ["y", "yes"].contains((readLine() ?? "").lowercased().trimmingCharacters(in: .whitespaces)) else { throw BlockFailure("not allowed, so nothing was changed") }
    }

    private static func put(_ f: Fetched, _ a: Asked) throws -> InstalledPlugin {
        let fm = FileManager.default
        let p = InstalledPlugin(name: f.manifest.name, about: f.manifest.about, from: a.from, ref: a.ref, folder: a.folder, commit: f.commit,
                                allowed: PluginNeed.allCases.filter(f.needs.contains))
        // Until its record is written, one without may do nothing.
        let old = InstalledPlugin.home + "/.old-" + UUID().uuidString
        if fm.fileExists(atPath: p.place) { try fm.moveItem(atPath: p.place, toPath: old) }
        do { try fm.moveItem(atPath: f.root, toPath: p.place) } catch { try? fm.moveItem(atPath: old, toPath: p.place); throw error }
        try? fm.removeItem(atPath: old)
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try e.encode(p).write(to: URL(fileURLWithPath: InstalledPlugin.record(p.name)), options: .atomic)
        chmod(InstalledPlugin.record(p.name), 0o600)
        return p
    }

    static func install(_ a: Asked) throws -> InstalledPlugin {
        let f = try fetch(a.from, ref: a.ref, folder: a.folder)
        defer { try? FileManager.default.removeItem(atPath: f.temporary) }
        try check(f, is: a.commit)
        if InstalledPlugin.get(f.manifest.name) != nil { throw BlockFailure("\(f.manifest.name) is installed; cx plugin update \(f.manifest.name)") }
        if let why = taken(f) { throw BlockFailure(why) }
        try ask(f, had: nil, allow: a.allow)
        return try put(f, a)
    }

    /// What there is to install, or to update to, without doing so. For whoever
    /// asks the user somewhere else than here.
    static func look(_ a: Asked, at p: InstalledPlugin?) throws -> PluginOffer {
        let f = try fetch(a.from, ref: a.ref, folder: a.folder)
        defer { try? FileManager.default.removeItem(atPath: f.temporary) }
        if p == nil, InstalledPlugin.get(f.manifest.name) != nil { throw BlockFailure("\(f.manifest.name) is installed already") }
        if let why = taken(f) { throw BlockFailure(why) }
        return .init(name: f.manifest.name, about: f.manifest.about, commit: f.commit, needs: PluginNeed.allCases.filter(f.needs.contains),
                     has: p?.allowed, isNew: f.commit != p?.commit)
    }
    private static func check(_ f: Fetched, is commit: String?) throws {
        guard commit == nil || f.commit == commit else { throw BlockFailure("it has changed since you looked at it; look again") }
    }

    /// Nil when there is nothing new.
    static func update(_ p: InstalledPlugin, allow: Set<PluginNeed>?, commit: String? = nil) throws -> InstalledPlugin? {
        let f = try fetch(p.from, ref: p.ref, folder: p.folder)
        defer { try? FileManager.default.removeItem(atPath: f.temporary) }
        guard f.commit != p.commit else { return nil }
        try check(f, is: commit)
        guard f.manifest.name == p.name else { throw BlockFailure("it is named \(f.manifest.name) now; remove \(p.name) and install it anew") }
        if let why = taken(f) { throw BlockFailure(why) }
        try ask(f, had: Set(p.allowed), allow: allow)
        return try put(f, .init(from: p.from, ref: p.ref, folder: p.folder, allow: nil))
    }

    static func remove(_ p: InstalledPlugin) throws {
        // The record first: files without one may do nothing.
        try FileManager.default.removeItem(atPath: InstalledPlugin.record(p.name))
        try FileManager.default.removeItem(atPath: p.place)
    }

    static func create(_ name: String) throws -> String {
        guard BlockContract.isName(name) else { throw BlockFailure("a name is of small letters, digits, - and _, and starts with a letter") }
        // Made with it, it couldn't be installed here.
        guard !names("blocks", besides: name).contains(name) else { throw BlockFailure("there is a block named \(name) already; choose another name") }
        let dir = FileManager.default.currentDirectoryPath + "/" + name
        guard !FileManager.default.fileExists(atPath: dir) else { throw BlockFailure("there is a \(name) here already") }
        try FileManager.default.createDirectory(atPath: dir + "/blocks", withIntermediateDirectories: true)
        try """
        {
          "name": "\(name)",
          "about": "What it is, in a line",
          "api": \(BlockContract.version),
          "needs": []
        }

        """.write(toFile: dir + "/plugin.json", atomically: true, encoding: .utf8)
        try """
        return {
          api = \(BlockContract.version),
          about = "A list to add to",
          state = { { "items", "list", "What is in it", required = true } },
          methods = {
            add = {
              "Add a line",
              takes = { { "text", "text", "The line", required = true } },
              run = function(self, args)
                local items = { table.unpack(self.state.items) }
                items[#items + 1] = args.text
                self:set { items = items }
              end,
            },
          },
          open = function(self) if not self.state.items then self:set { items = {} } end end,
          view = function(self)
            local rows = {}
            for i, item in ipairs(self.state.items) do rows[i] = { id = tostring(i), title = item } end
            return {
              title = "\(name)",
              note = #rows == 0 and "Nothing is in it yet." or nil,
              parts = {
                { kind = "field", title = "Add a line", into = "text", call = { method = "add" } },
                { kind = "rows", rows = rows },
              },
            }
          end,
        }

        """.write(toFile: dir + "/blocks/\(name).lua", atomically: true, encoding: .utf8)
        return dir
    }
}

/// The commands that change what is installed. False for another command.
func pluginStore(_ words: [String]) throws -> Bool {
    let verb = words.first ?? ""
    guard ["look", "install", "update", "remove", "show", "new"].contains(verb) else { return false }
    if let host { fail("run it there: ssh \(host) cx plugin \(verb)", 64) }
    if verb != "new", let no = Policy.current.refusal(.plugins) { fail(no) }
    var names: [String] = [], ref: String?, folder: String?, allow: Set<PluginNeed>?, commit: String?, json = false, rest = words.dropFirst()
    while let w = rest.popFirst() {
        func value() -> String { rest.popFirst() ?? { fail("\(w) needs a value", 64) }() }
        switch w {
        case "--json": json = true
        case "--ref" where verb == "install" || verb == "look": ref = value()
        case "--path" where verb == "install" || verb == "look": folder = value()
        case "--commit" where verb == "install" || verb == "update": commit = value()
        case "--allow" where verb == "install" || verb == "update":
            allow = Set(value().split(separator: ",").map { s in
                PluginNeed(rawValue: String(s)) ?? { fail("--allow takes \(PluginNeed.allCases.map(\.rawValue).joined(separator: ", "))", 64) }()
            })
        case _ where w.hasPrefix("-"): fail("plugin \(verb) has no option \(w)", 64)
        default: names.append(w)
        }
    }
    func installed(_ n: String) -> InstalledPlugin {
        guard let p = InstalledPlugin.get(n) else { fail("no plugin named \(n) was installed", 2) }
        return p
    }
    func one(_ what: String) -> String {
        guard names.count == 1 else { fail("plugin \(verb) needs \(what)", 64) }
        return names[0]
    }
    do {
        switch verb {
        case "new":
            let dir = try PluginStore.create(one("a name"))
            try json ? printJSON(["path": dir]) : print("\(dir)\nTry it: cx block check \(names[0])/blocks/\(names[0]).lua")
        case "look":
            let what = one("the address of a repository, or the name of an installed plugin"), old = InstalledPlugin.get(what)
            let at = try old.map { PluginStore.Asked(from: $0.from, ref: $0.ref, folder: $0.folder, allow: nil) }
                ?? .init(from: PluginStore.address(what), ref: ref, folder: folder, allow: nil)
            let o = try PluginStore.look(at, at: old)
            if json { try printJSON(o) } else {
                print("\(o.name) at \(o.commit.prefix(10))\(o.isNew ? "" : ", which is installed")\n  \(o.about)")
                for n in o.needs { print("  \(n.rawValue.padding(toLength: 6, withPad: " ", startingAt: 0))\(n.about)") }
            }
        case "install":
            let p = try PluginStore.install(.init(from: PluginStore.address(one("the address of a repository")), ref: ref, folder: folder, allow: allow, commit: commit))
            if json { try printJSON(p) } else {
                print("installed \(p.name) at \(p.commit.prefix(10))")
                for b in p.files("blocks") { print("  cx block open \(b.name)") }
                for s in p.files("plugins") { print("  cx plugin run \(s.name)") }
            }
        case "update":
            var new: [InstalledPlugin] = [], failed = false
            for p in names.isEmpty ? InstalledPlugin.all : names.map(installed) {
                do {
                    let n = try PluginStore.update(p, allow: allow, commit: commit)
                    if let n { new.append(n) }
                    if !json { print(n.map { "\(p.name)  \(p.commit.prefix(10)) → \($0.commit.prefix(10))" } ?? "\(p.name)  nothing new") }
                } catch { failed = true; FileHandle.standardError.write(Data("cx: \(p.name): \(error)\n".utf8)) }
            }
            if json { try printJSON(new) }
            if failed { exit(1) }
        case "remove":
            try PluginStore.remove(installed(one("a name")))
            try finished("removed \(names[0])")
        default:
            let all = names.isEmpty ? InstalledPlugin.all : names.map(installed)
            if json { try printJSON(all); break }
            for p in all {
                print("\(p.name): \(p.about)\n  from     \(p.from)\(p.folder.map { " \($0)" } ?? "")\(p.ref.map { " at \($0)" } ?? "")\n  commit   \(p.commit)")
                for (i, n) in p.allowed.enumerated() { print("  \(i == 0 ? "allowed" : "       ")  \(n.rawValue): \(n.about)") }
                if p.allowed.isEmpty { print("  allowed  nothing outside of itself") }
                for b in p.files("blocks") { print("  block    \(b.name)") }
                for s in p.files("plugins") { print("  plugin   \(s.name)") }
            }
        }
    } catch let e as BlockFailure { fail(e.description) }
    return true
}
