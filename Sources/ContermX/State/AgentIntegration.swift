import Foundation

/// The agents that tell what they do once something is added to their settings,
/// in the order of Settings › Agents.
enum AgentIntegration: CaseIterable {
    case claude, codex, opencode, gemini

    var entry: SettingsEntry.ID {
        switch self {
        case .claude: .claude
        case .codex: .codex
        case .opencode: .opencode
        case .gemini: .gemini
        }
    }

    /// Each makes its folder when it first runs.
    private var folder: String {
        switch self {
        case .claude: ".claude"
        case .codex: ".codex"
        case .opencode: ".config/opencode"
        case .gemini: ".gemini"
        }
    }

    /// Those that have run on this Mac.
    static func found(home: String) -> [Self] {
        allCases.filter { FileManager.default.fileExists(atPath: home + "/" + $0.folder) }
    }

    @MainActor var isInstalled: Bool {
        switch self {
        case .claude: ClaudeIntegration.isInstalled
        case .codex: CodexIntegration.isInstalled
        case .opencode: OpenCodeIntegration.isInstalled
        case .gemini: GeminiIntegration.isInstalled
        }
    }

    @MainActor func set(_ on: Bool) {
        switch self {
        case .claude: on ? ClaudeIntegration.install() : ClaudeIntegration.uninstall()
        case .codex: on ? CodexIntegration.install() : CodexIntegration.uninstall()
        case .opencode: on ? OpenCodeIntegration.install() : OpenCodeIntegration.uninstall()
        case .gemini: on ? GeminiIntegration.install() : GeminiIntegration.uninstall()
        }
    }
}
