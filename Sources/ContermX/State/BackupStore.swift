import AppKit
import Foundation

/// Export / import a single portable Conterm X backup file. A backup
/// captures everything that makes a Conterm X install "yours":
///
///   • App settings — every `conterm.*` UserDefaults key (Preferences).
///   • Sessions, notes, tab groups — the JSON stores under
///     `~/.config/conterm-x/`.
///   • Conterm X config — `~/.config/conterm-x/config`.
///   • Ghostty config — `~/.config/ghostty/config`.
///   • What the user wrote for it — the Lua files beside the config, and the
///     folders `themes`, `plugins` and `blocks`.
///
/// The file is an XML property list (human-inspectable, type-exact for
/// the preference values). Restore writes the files back and reloads
/// the preference keys, then offers a relaunch so the live stores pick
/// up the restored state.
@MainActor
enum BackupStore {
    private static let schema = 1
    private static var home: String { InstanceState.userHome }
    private static var ownRoot: String { (InstanceState.configPath("config") as NSString).deletingLastPathComponent }

    /// Backup-relative path → absolute on-disk path. The list is a
    /// whitelist: restore only ever writes to one of these exact
    /// locations, so a hand-edited or hostile backup can't use a
    /// `../` relative path to escape the config directories.
    private static var files: [(rel: String, abs: String)] {
        [
            ("conterm/config",          InstanceState.configPath("config")),
            ("conterm/sessions.json",   InstanceState.configPath("sessions.json")),
            ("conterm/notes.json",      InstanceState.configPath("notes.json")),
            ("conterm/tab-groups.json", InstanceState.configPath("tab-groups.json")),
            ("ghostty/config",          "\(home)/.config/ghostty/config"),
        ]
    }

    // MARK: - The user's own files

    private static let folders = ["themes", "plugins", "blocks"]

    /// Whether a path in a backup is one of the user's own files: a Lua file,
    /// or something in one of the folders. A backup can come from anywhere, so
    /// a path that leads out of them, or to a hidden file, is none.
    static func isOwn(_ path: String) -> Bool {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") }) else { return false }
        return parts.count == 1 ? path.hasSuffix(".lua") : folders.contains(String(parts[0]))
    }

    /// The user's own files under `root`, by their path in it. Hidden ones,
    /// such as a `.git`, stay behind.
    static func ownFiles(in root: String) -> [String: [String: Any]] {
        let fm = FileManager.default
        var paths = (try? fm.contentsOfDirectory(atPath: root)) ?? []
        for f in folders {
            // The folder may be a link, to a checkout of dotfiles perhaps.
            let real = URL(fileURLWithPath: root + "/" + f).resolvingSymlinksInPath().path
            guard let inside = fm.enumerator(atPath: real) else { continue }
            for case let p as String in inside {
                if (p as NSString).lastPathComponent.hasPrefix(".") { inside.skipDescendants() } else { paths.append(f + "/" + p) }
            }
        }
        var out: [String: [String: Any]] = [:]
        for p in paths where isOwn(p) {
            // A folder has no contents and is made again with what is in it.
            guard let d = fm.contents(atPath: root + "/" + p) else { continue }
            out[p] = ["data": d, "runs": fm.isExecutableFile(atPath: root + "/" + p)]
        }
        return out
    }

    static func putBack(_ own: [String: [String: Any]], in root: String) {
        let fm = FileManager.default
        for (p, f) in own where isOwn(p) {
            guard let d = f["data"] as? Data else { continue }
            let to = URL(fileURLWithPath: root + "/" + p)
            try? fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? d.write(to: to, options: .atomic)
            if f["runs"] as? Bool == true { try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: to.path) }
        }
    }

    // MARK: - Serialization

    /// Assemble the current install into a property-list blob, or nil
    /// if serialization fails.
    static func makeBackupData() -> Data? {
        var preferences: [String: Any] = [:]
        for (k, v) in InstanceState.defaults.dictionaryRepresentation()
        where k.hasPrefix("conterm.") {
            preferences[k] = v
        }
        var contents: [String: String] = [:]
        for f in files {
            // The open windows are with the session server, not in the file.
            if f.rel == "conterm/sessions.json", let s = SessionStore.openWindowsJSON() {
                contents[f.rel] = s
            } else if let s = try? String(contentsOfFile: f.abs, encoding: .utf8) {
                contents[f.rel] = s
            }
        }
        let root: [String: Any] = [
            "schema": schema,
            "appVersion": (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "",
            "createdAt": Date(),
            "preferences": preferences,
            "files": contents,
            "own": ownFiles(in: ownRoot),
        ]
        return try? PropertyListSerialization.data(fromPropertyList: root,
                                                   format: .xml, options: 0)
    }

    /// What a file holds, or nil if it isn't a recognizable Conterm X backup.
    static func read(_ data: Data) -> [String: Any]? {
        guard let root = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any],
              root["files"] != nil || root["preferences"] != nil else { return nil }
        return root
    }

    /// Restore preference keys and write the captured files back to disk.
    private static func restore(_ root: [String: Any]) {
        if let preferences = root["preferences"] as? [String: Any] {
            let ud = InstanceState.defaults
            for (k, v) in preferences where k.hasPrefix("conterm.") {
                ud.set(v, forKey: k)
            }
        }
        if let own = root["own"] as? [String: [String: Any]] { putBack(own, in: ownRoot) }
        if let contents = root["files"] as? [String: String] {
            for f in files {
                guard let body = contents[f.rel] else { continue }
                let dir = (f.abs as NSString).deletingLastPathComponent
                try? FileManager.default.createDirectory(
                    atPath: dir, withIntermediateDirectories: true)
                try? body.write(toFile: f.abs, atomically: true, encoding: .utf8)
            }
        }
    }

    // MARK: - Panels (UI entry points)

    static func exportWithPanel() {
        guard let data = makeBackupData() else {
            alert("Backup failed", "Couldn't assemble the backup.")
            return
        }
        let panel = NSSavePanel()
        panel.title = "Back Up Conterm X"
        panel.nameFieldStringValue = defaultBackupName()
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try data.write(to: url) }
        catch { alert("Backup failed", error.localizedDescription) }
    }

    static func restoreWithPanel() {
        let panel = NSOpenPanel()
        panel.title = "Restore Conterm X"
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        restore(from: url)
    }

    static func restore(from file: URL) {
        guard let root = (try? Data(contentsOf: file)).flatMap(read) else {
            alert("Restore failed", "That file isn't a valid Conterm X backup.")
            return
        }
        question(root).ask {
            guard $0 == 0 else { return }
            restore(root)
            promptRelaunch()
        }
    }

    // MARK: - Helpers

    private static func defaultBackupName() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        return "ContermX-\(f.string(from: Date())).contermbackup"
    }

    private static func alert(_ title: String, _ message: String) {
        DropAlert(topic: "Backup", title: title, message: message, tone: .bad).ask()
    }

    /// Asked with the file read and nothing written yet.
    static func question(_ root: [String: Any]) -> DropAlert {
        let from = (root["createdAt"] as? Date).map { " from \($0.formatted(date: .long, time: .shortened))" } ?? ""
        return DropAlert(topic: "Backup", title: "Replace your settings?",
                         message: "The backup\(from) takes the place of your settings, tab groups, themes, plugins and config files, "
                             + "Ghostty's included. To be able to go back, cancel and back up first.",
                         tone: .warn, buttons: ["Replace", "Cancel"], returnAnswers: false)
    }

    private static func promptRelaunch() {
        DropAlert(topic: "Backup", title: "Backup restored",
                  message: "Conterm X needs to relaunch to apply the restored "
                      + "sessions and settings.",
                  buttons: ["Relaunch Now", "Later"]
        ).ask { if $0 == 0 { relaunch() } }
    }

    private static func relaunch() {
        let task = Process()
        task.launchPath = "/usr/bin/open"
        task.arguments = ["-n", Bundle.main.bundlePath]
        try? task.run()
        (NSApp.delegate as? AppDelegate)?.quitCompletely(nil)
    }
}
