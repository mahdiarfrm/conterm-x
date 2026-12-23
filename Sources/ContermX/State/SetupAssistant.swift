import Foundation

/// The config files of this app and of those it can take over from, and the
/// ways to bring one in.
@MainActor
enum SetupAssistant {
    private static var home: String { InstanceState.userHome }
    static var contermDir: String { InstanceState.configDir }
    static var contermConfigPath: String { "\(contermDir)/config" }

    /// Every standard place Ghostty might store its config, in
    /// search order. Conterm X's macOS app uses an XDG-style path; the
    /// Ghostty.app bundle stores it under Application Support (with
    /// either `config` or `config.ghostty` depending on version).
    /// See https://ghostty.org/docs/config — "Configuration Files".
    static var ghosttyConfigCandidates: [String] {
        [
            "\(home)/.config/ghostty/config",
            "\(home)/Library/Application Support/com.mitchellh.ghostty/config",
            "\(home)/Library/Application Support/com.mitchellh.ghostty/config.ghostty",
        ]
    }

    /// The first existing Ghostty config, or the XDG path as a
    /// placeholder when none exists (so the wizard / settings can
    /// still show *something*).
    static var ghosttyConfigPath: String {
        ghosttyConfigCandidates.first(where: {
            FileManager.default.fileExists(atPath: $0)
        }) ?? ghosttyConfigCandidates[0]
    }

    static func ghosttyConfigExists() -> Bool {
        ghosttyConfigCandidates.contains(where: {
            FileManager.default.fileExists(atPath: $0)
        })
    }

    /// Conterm's own config, if this Mac has one with settings in it.
    static var contermOriginalPath: String { "\(home)/.config/conterm/config" }

    /// Whether a config has real (uncommented) settings. The seeded
    /// template is all comments, so it doesn't count.
    static func hasSettings(at path: String) -> Bool {
        guard let content = try? String(contentsOfFile: path, encoding: .utf8) else { return false }
        return content.split(whereSeparator: \.isNewline).contains {
            let line = $0.trimmingCharacters(in: .whitespaces)
            return !line.isEmpty && !line.hasPrefix("#")
        }
    }

    /// Copy the current conterm config to a timestamped `.backup.*`
    /// sibling before any destructive operation, so a mis-click in
    /// the wizard or Settings can never silently destroy hand-edited
    /// settings. Returns the backup path for log/UX use.
    @discardableResult
    static func backupContermConfig() -> String? {
        let path = contermConfigPath
        guard FileManager.default.fileExists(atPath: path) else { return nil }
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyyMMdd-HHmmss"
        let backup = "\(path).backup.\(fmt.string(from: Date()))"
        try? FileManager.default.copyItem(atPath: path, toPath: backup)
        return backup
    }

    /// Takes over Conterm's config as it is. A copy, not an include: Conterm
    /// reads the files it includes before its own lines, which only the main
    /// config gets here.
    static func copyContermConfig() {
        guard let content = try? String(contentsOfFile: contermOriginalPath, encoding: .utf8) else { return }
        backupContermConfig()
        try? FileManager.default.createDirectory(atPath: contermDir, withIntermediateDirectories: true)
        try? content.write(toFile: contermConfigPath, atomically: true, encoding: .utf8)
    }

    /// Write a clean Conterm X config seeded with the standard `config-file`
    /// reference removed, for Settings' "Reset to defaults".
    static func writeFreshConfig() {
        backupContermConfig()
        let seed = """
        # Conterm X config. Ghostty syntax — full reference at
        # https://ghostty.org/docs/config/reference
        #
        # Conterm X reads only THIS file (plus its bundled defaults). To
        # also pull in your Ghostty config, uncomment the next line:
        #
        # config-file = \(ghosttyConfigPath)

        # font-family = "JetBrains Mono"
        # font-size = 13
        # theme = "Tokyo Night"
        # background-opacity = 0.85
        # background-blur = 0
        """
        try? FileManager.default.createDirectory(atPath: contermDir,
                                                 withIntermediateDirectories: true)
        try? seed.write(toFile: contermConfigPath,
                        atomically: true, encoding: .utf8)
    }

    /// Write a conterm config that simply *includes* the user's Ghostty
    /// config via libghostty's `config-file` directive. Edits in either
    /// file then flow through to Conterm X on reload — one file to know
    /// about, no copying.
    ///
    /// Non-destructive: if the conterm config already exists with
    /// user content, the include line is prepended (after a backup)
    /// instead of replacing the file. Idempotent — a second call
    /// with the same target is a no-op.
    static func linkGhosttyConfig() {
        let path = contermConfigPath
        let target = ghosttyConfigPath
        try? FileManager.default.createDirectory(atPath: contermDir,
                                                 withIntermediateDirectories: true)

        if let existing = try? String(contentsOfFile: path, encoding: .utf8),
           !existing.isEmpty {
            // Already linked? Don't double-add.
            if isLinkedToGhostty() { return }
            backupContermConfig()
            let header = """
            # Linked to your Ghostty config — pulls in every line of
            # \(target). Overrides below stay Conterm X-only.
            config-file = \(target)


            """
            try? (header + existing).write(toFile: path,
                                           atomically: true, encoding: .utf8)
            return
        }
        let seed = """
        # Conterm X config — linked to your Ghostty config.
        #
        # The include below pulls in every line of
        # \(target)
        # so both apps stay in sync. Anything you write under the
        # include OVERRIDES the Ghostty value for Conterm X only.

        config-file = \(target)

        # Conterm X-only overrides go here. For example:
        # font-size = 14
        # background-blur = 0
        """
        try? seed.write(toFile: path,
                        atomically: true, encoding: .utf8)
    }

    /// Whether the current conterm config delegates to Ghostty via a
    /// `config-file = ...ghostty/config` include line.
    static func isLinkedToGhostty() -> Bool {
        guard let content = try? String(contentsOfFile: contermConfigPath,
                                        encoding: .utf8) else { return false }
        for raw in content.split(separator: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#") { continue }
            if line.lowercased().hasPrefix("config-file"),
               line.contains("ghostty/config") {
                return true
            }
        }
        return false
    }
}
