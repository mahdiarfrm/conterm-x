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
                        Text("A macOS terminal built on \(AppInfo.engine.name).").foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
            Section {
                LabeledContent("Version", value: AppInfo.version)
                LabeledContent(AppInfo.engine.name, value: AppInfo.engine.version)
                if let build = AppInfo.engine.build { LabeledContent("Core build", value: build) }
                LabeledContent("License", value: "MIT")
            }
            Section {
                LabeledContent("Source code") { Link("GitHub", destination: AppInfo.project).foregroundStyle(.primary) }
                LabeledContent("Problems and ideas") { Link("Report a bug", destination: AppInfo.issues).foregroundStyle(.primary) }
            }
            Section {
                ForEach(AppInfo.engine.credits, id: \.self) { Text($0) }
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
    static let engine = Ghostty.engine

    /// From Info.plist, so it follows every build.
    static var version: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "0.0"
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
