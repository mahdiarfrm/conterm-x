import AppKit
import Combine
import SwiftUI

/// The About window: a plain, small macOS window.
@MainActor
final class AboutPanel {
    static let shared = AboutPanel()
    private var window: UtilityWindow?
    private var tint: AnyCancellable?

    func show() {
        let win = window ?? make()
        window = win
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func make() -> UtilityWindow {
        let win = UtilityWindow(contentRect: .zero,
                                styleMask: [.titled, .closable, .fullSizeContentView],
                                backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.title = "About Conterm X"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isMovableByWindowBackground = true
        win.contentViewController = NSHostingController(rootView: AboutView())
        tint = (NSApp.delegate as? AppDelegate)?.prefs.$lightGlass
            .sink { [weak win] in win?.appearance = NSAppearance(named: $0 ? .aqua : .darkAqua) }
        win.center()
        return win
    }
}

private struct AboutView: View {
    var body: some View {
        VStack(spacing: 14) {
            AppIconImage(size: 112)
            VStack(spacing: 4) {
                Text("Conterm X").font(.title.weight(.semibold))
                Text("Version \(AppInfo.version)").foregroundStyle(.secondary)
                Text("libghostty \(AppInfo.libghostty)").foregroundStyle(.secondary)
            }
            .textSelection(.enabled)
            HStack {
                Link("GitHub", destination: AppInfo.project)
                Link("Report a bug", destination: AppInfo.issues)
            }
            .buttonStyle(.bordered)
            VStack(spacing: 3) {
                ForEach(AppInfo.credits, id: \.self) { Text($0) }
                Text(AppInfo.copyright).padding(.top, 6)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 28)
        .padding(.top, 12)
        .padding(.bottom, 26)
        .frame(width: 320)
    }
}
