import Foundation

/// What a plugin that was installed may do. One that the user put in a folder
/// by hand is theirs, and may do what they can.
public enum PluginNeed: String, Codable, CaseIterable, Sendable {
    case look, read, web, run
    public var about: String {
        switch self {
        case .look: "see your sessions and what is in their terminals"
        case .read: "read your files"
        case .web: "show web pages, which can tell others what it knows"
        case .run: "run commands: everything that you can do yourself"
        }
    }
}

/// `plugin.json` at the top of a plugin's folder.
public struct PluginManifest: Codable, Sendable, Equatable {
    public var name: String, about: String
    /// The version of the block contract it was made for.
    public var api: Int?
    public var needs: [String]?
    public init(name: String, about: String, api: Int? = nil, needs: [String]? = nil) {
        self.name = name; self.about = about; self.api = api; self.needs = needs
    }

    public static func read(_ folder: String) throws -> PluginManifest {
        guard let d = FileManager.default.contents(atPath: folder + "/plugin.json") else { throw BlockFailure("there is no plugin.json, so it is no plugin") }
        let m: PluginManifest
        do { m = try JSONDecoder().decode(PluginManifest.self, from: d) } catch {
            throw BlockFailure("plugin.json must be an object with name and about, and needs as a list")
        }
        guard BlockContract.isName(m.name) else { throw BlockFailure("the name in plugin.json must be of small letters, digits, - and _, and start with a letter") }
        // It is shown right above what the plugin asks for, and must neither
        // hide nor imitate that.
        guard m.about.count <= 200, !m.about.unicodeScalars.contains(where: {
            [.control, .format, .lineSeparator, .paragraphSeparator].contains($0.properties.generalCategory)
        }) else { throw BlockFailure("about in plugin.json must be one line of at most 200 characters") }
        if let api = m.api, api > BlockContract.version {
            throw BlockFailure("it needs version \(api) of the block contract, and this Conterm X has \(BlockContract.version); update Conterm X")
        }
        _ = try m.asks()
        return m
    }
    /// One this version doesn't know is no reason to go on without it.
    public func asks() throws -> Set<PluginNeed> {
        try Set((needs ?? []).map {
            guard let n = PluginNeed(rawValue: $0) else {
                throw BlockFailure("it needs “\($0)”, which this Conterm X doesn't know; there are \(PluginNeed.allCases.map(\.rawValue).joined(separator: ", "))")
            }
            return n
        })
    }
}

/// What `cx plugin look` found: a plugin that could be installed, or the newest
/// of one that is.
public struct PluginOffer: Codable, Sendable, Equatable {
    public var name: String, about: String, commit: String
    public var needs: [PluginNeed]
    /// What the installed one was allowed.
    public var has: [PluginNeed]?
    /// Not the commit that is installed.
    public var isNew: Bool
    public init(name: String, about: String, commit: String, needs: [PluginNeed], has: [PluginNeed]?, isNew: Bool) {
        self.name = name; self.about = about; self.commit = commit; self.needs = needs; self.has = has; self.isNew = isNew
    }
    /// What the user hasn't allowed yet.
    public var asks: [PluginNeed] { needs.filter { has?.contains($0) != true } }
}

/// A plugin that was installed: where it came from and what it was allowed.
/// Kept beside its folder, where the plugin itself has no say.
public struct InstalledPlugin: Codable, Sendable, Equatable {
    public var name: String, about: String
    public var from: String
    /// A branch or tag, and a folder in the repository, where one was named.
    public var ref: String?, folder: String?
    public var commit: String
    public var allowed: [PluginNeed]
    public init(name: String, about: String, from: String, ref: String?, folder: String?, commit: String, allowed: [PluginNeed]) {
        self.name = name; self.about = about; self.from = from; self.ref = ref; self.folder = folder; self.commit = commit; self.allowed = allowed
    }

    public static var home: String { (CxConfig.path as NSString).deletingLastPathComponent + "/installed" }
    public var place: String { Self.home + "/" + name }
    public static func record(_ name: String) -> String { home + "/" + name + ".json" }

    public static func get(_ name: String) -> InstalledPlugin? {
        FileManager.default.contents(atPath: record(name)).flatMap { try? JSONDecoder().decode(Self.self, from: $0) }.flatMap { $0.name == name ? $0 : nil }
    }
    /// By name. None while an administrator has turned them off.
    public static var all: [InstalledPlugin] {
        guard !Policy.current.forbids(.plugins) else { return [] }
        return ((try? FileManager.default.contentsOfDirectory(atPath: home)) ?? []).filter { $0.hasSuffix(".json") }.sorted()
            .compactMap { get(String($0.dropLast(5))) }
    }

    /// The files in one of its folders, by the names they go by.
    public func files(_ kind: String) -> [(name: String, path: String)] { PluginFiles.list(place + "/" + kind, programs: kind == "blocks") }
}

public enum PluginFiles {
    /// Lua files, and for blocks programs too: any other file that can be run.
    public static func list(_ dir: String, programs: Bool) -> [(name: String, path: String)] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir)) ?? []).sorted().compactMap { f in
            let path = dir + "/" + f
            guard f.hasSuffix(".lua") || programs && isProgram(path) else { return nil }
            return (name(path), path)
        }
    }
    public static func name(_ path: String) -> String { ((path as NSString).lastPathComponent as NSString).deletingPathExtension }
    public static func isProgram(_ path: String) -> Bool {
        var isFolder: ObjCBool = false
        guard !path.hasSuffix(".lua"), !(path as NSString).lastPathComponent.hasPrefix(".") else { return false }
        return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) && !isFolder.boolValue && access(path, X_OK) == 0
    }
}

/// The limits that a file runs under.
public struct PluginGrant: Sendable {
    public var name: String, allowed: Set<PluginNeed>
    public init(name: String, allowed: Set<PluginNeed>) { self.name = name; self.allowed = allowed }

    /// Nil for a file of the user's own or of Conterm X, which has none. One
    /// whose record can't be read may do nothing.
    public static func of(_ path: String) -> PluginGrant? {
        guard let home = real(InstalledPlugin.home), let file = place(path), file.hasPrefix(home + "/") else { return nil }
        let name = String(file.dropFirst(home.count + 1).prefix { $0 != "/" })
        guard !Policy.current.forbids(.plugins), let p = InstalledPlugin.get(name) else { return .init(name: name, allowed: []) }
        return .init(name: name, allowed: Set(p.allowed))
    }
    private static func real(_ p: String) -> String? {
        guard let r = realpath(p, nil) else { return nil }
        defer { free(r) }
        return String(cString: r)
    }
    /// Where a file is, or was: a block of a plugin that was removed can still be
    /// open, and its file is still that plugin's and not the user's own.
    private static func place(_ path: String) -> String? {
        var at = (path as NSString).standardizingPath, gone: [String] = []
        while true {
            if let r = real(at) { return ([r] + gone.reversed()).joined(separator: "/") }
            let last = (at as NSString).lastPathComponent
            guard at.hasPrefix("/"), at != "/", last != ".." else { return nil }
            gone.append(last)
            at = (at as NSString).deletingLastPathComponent
        }
    }

    /// Whether a file is in the plugin's own folder, also by where a link leads.
    func isOwn(_ path: String) -> Bool {
        guard let home = Self.real(InstalledPlugin.home), let file = Self.place(path) else { return false }
        return file.hasPrefix(home + "/" + name + "/")
    }

    public func has(_ n: PluginNeed) -> Bool { allowed.contains(n) || allowed.contains(.run) }
    public func refusal(_ n: PluginNeed, _ what: String) -> String? {
        has(n) ? nil : "\(what): the plugin \(name) was not allowed to \(n.about) (\(n.rawValue))"
    }

    /// What a view may show. Every address counts, since asking for one can
    /// carry something away, and one of this machine can have an effect.
    public func refusal(_ v: BlockView) -> String? {
        for p in v.parts ?? [] where p.url != nil || p.kind == BlockView.Kind.page.rawValue {
            if let no = refusal(.web, "a \(p.kind)") { return no }
        }
        for p in v.parts ?? [] where p.kind == BlockView.Kind.file.rawValue || p.kind == BlockView.Kind.page.rawValue && p.file != nil {
            if let no = refusal(.read, "a file") { return no }
        }
        // A picture that the plugin brought along is its own to show. Any other
        // is a file of the user's, which a plugin that may not read shall not
        // put before them as its own either.
        for p in v.parts ?? [] where p.kind == BlockView.Kind.image.rawValue {
            if let file = p.file, !isOwn(file), let no = refusal(.read, "a picture that is a file") { return no }
        }
        // It is given what the user points at, with a picture, of any page: also
        // of one that only they may see.
        for p in v.parts ?? [] where p.point != nil {
            if let no = refusal(.run, "a page to point at") { return no }
        }
        // The picture kept of a page, which may be a file or a server of this machine.
        for r in (v.rows ?? []) + (v.parts ?? []).flatMap({ $0.rows ?? [] }) where r.page != nil {
            if let no = refusal(.read, "a row with a page") { return no }
        }
        // Opening a file can start it, and the plugin may have brought it along.
        for r in (v.rows ?? []) + (v.parts ?? []).flatMap({ $0.rows ?? [] }) where r.file != nil {
            if let no = refusal(.run, "a row with a file") { return no }
        }
        // It is copied to wherever the row is dragged.
        for r in (v.rows ?? []) + (v.parts ?? []).flatMap({ $0.rows ?? [] }) where r.path != nil {
            if let no = refusal(.read, "a row with a path") { return no }
        }
        return nil
    }
}
