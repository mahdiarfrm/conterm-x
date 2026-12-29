import SwiftUI

struct AboutPage: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    AppIconImage(size: 64)
                    VStack(alignment: .leading, spacing: 4) {
                        WelcomeWordmark(style: WelcomeColor.wordmark(scheme == .light), height: 44)
                        Text("A macOS terminal built on libghostty.").foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
            Section {
                LabeledContent("Version", value: AppInfo.version)
                LabeledContent("libghostty", value: AppInfo.libghostty)
                LabeledContent("Core build", value: AppInfo.coreBuild)
                if let engine = AppInfo.engine { LabeledContent("Terminal of the server", value: engine) }
                LabeledContent("License", value: "MIT")
            }
            Section {
                LabeledContent("Source code") { Link("GitHub", destination: AppInfo.project).foregroundStyle(.primary) }
                LabeledContent("Problems and ideas") { Link("Report a bug", destination: AppInfo.issues).foregroundStyle(.primary) }
            }
            Section {
                ForEach(AppInfo.credits, id: \.self) { Text($0) }
            } header: {
                Text("Credits")
            } footer: {
                Text(AppInfo.copyright)
            }
        }
    }
}

/// Facts about this build, for Settings and the About window.
@MainActor
enum AppInfo {
    static let project = URL(string: "https://github.com/mahdiarfrm/conterm-x")!
    static let issues = URL(string: "https://github.com/mahdiarfrm/conterm-x/issues")!
    static let copyright = "© 2026 Mahdiyar Faramarzpour"
    static let credits = [
        "libghostty, the terminal core, by Mitchell Hashimoto.",
        "Ghostty's shell integration scripts for zsh and bash.",
    ]

    /// From Info.plist, so it follows every build.
    static var version: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.0"
    }

    /// What the server runs in place of Ghostty's terminal, in an edition that has
    /// another. Windows are drawn by libghostty in each.
    nonisolated static let engine = Bundle.main.object(forInfoDictionaryKey: "CXEngine") as? String

    /// Without the build metadata: `1.4.0-main+83fb956` reads `1.4.0-main`.
    static var libghostty: String {
        let raw = Ghostty.buildInfo.version
        let core = raw.split(separator: "+", maxSplits: 1).first.map(String.init) ?? raw
        return String(core.trimmingCharacters(in: CharacterSet(charactersIn: "-")).prefix(14))
    }

    /// libghostty's `ghostty_build_mode_e`, in header order.
    static var coreBuild: String {
        switch Ghostty.buildInfo.mode.rawValue {
        case 0:  "Debug"
        case 1:  "Release, safe"
        case 2:  "Release, fast"
        case 3:  "Release, small"
        default: "Unknown"
        }
    }
}

struct AppIconImage: View {
    let size: CGFloat

    var body: some View {
        if let icon = AppIcon.shown.image {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        }
    }
}
