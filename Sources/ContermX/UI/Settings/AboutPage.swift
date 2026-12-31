import CxCore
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
                LabeledContent("License", value: "MIT")
            }
            Section {
                LabeledContent("Source code") { Link("GitHub", destination: AppInfo.project).foregroundStyle(.primary) }
                LabeledContent("Problems and ideas") { Link("Report a bug", destination: AppInfo.newIssue).foregroundStyle(.primary) }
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
    static let guide = URL(string: "https://mahdiarfrm.github.io/conterm-x/guide/")!

    /// A new issue on GitHub with the versions in it. They are all it says of this
    /// Mac: issues are public, and what an address holds is sent as it is opened.
    static var newIssue: URL {
        newIssue(versions: "Conterm X \(version), libghostty \(libghostty), macOS \(CxTools.systemVersion)")
    }
    static func newIssue(versions: String) -> URL {
        let body = """
            **What I did**


            **What happened instead**


            **Versions**
            \(versions)

            **Report**
            Run `cx doctor report.txt` in a pane and attach the file. It has no names, addresses or paths in it.
            """
        var to = URLComponents(url: project.appendingPathComponent("issues/new"), resolvingAgainstBaseURL: false)!
        to.queryItems = [.init(name: "body", value: body)]
        // It stands for a space there.
        to.percentEncodedQuery = to.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return to.url!
    }

    static let copyright = "© 2026 Mahdiyar Faramarzpour"
    static let credits = [
        "libghostty, the terminal core, by Mitchell Hashimoto.",
        "Ghostty's shell integration scripts for zsh and bash.",
    ]

    /// From Info.plist, so it follows every build.
    static var version: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.0"
    }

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
