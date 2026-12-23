import AppKit
import Combine
import SwiftUI

/// The About window: one sheet of glass, everything on its centred axis.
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
        win.isOpaque = false
        win.backgroundColor = .clear
        win.contentViewController = NSHostingController(rootView: AboutView())
        tint = (NSApp.delegate as? AppDelegate)?.prefs.$lightGlass
            .sink { [weak win] in win?.appearance = NSAppearance(named: $0 ? .aqua : .darkAqua) }
        win.center()
        return win
    }
}

private struct AboutView: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 26) {
            VStack(spacing: 14) {
                AppIconImage(size: 112).rollUp(delay: 0)
                VStack(spacing: 6) {
                    RollUpText("Conterm X", font: Drop.title(30), color: Theme.textPrimary, startDelay: 0.06, step: 0.02)
                    Text("A terminal whose shells outlive its windows.")
                        .font(Drop.display(13, .regular))
                        .foregroundStyle(.secondary)
                        .rollUp(delay: 0.18)
                }
            }
            HStack(alignment: .top, spacing: 34) {
                DropFact(label: "Version", value: AppInfo.version, mono: true)
                DropFact(label: "libghostty", value: AppInfo.libghostty, mono: true)
                DropFact(label: "Core build", value: AppInfo.coreBuild)
                DropFact(label: "License", value: "MIT")
            }
            .rollUp(delay: 0.24, blurs: false)
            HStack(spacing: 10) {
                DropButton(title: "GitHub", symbol: "chevron.left.forwardslash.chevron.right") {
                    NSWorkspace.shared.open(AppInfo.project)
                }
                DropButton(title: "Report a bug", symbol: "ladybug") { NSWorkspace.shared.open(AppInfo.issues) }
            }
            .rollUp(delay: 0.30, blurs: false)
            VStack(spacing: 7) {
                ForEach(AppInfo.credits, id: \.self) { Text($0) }
                Text(AppInfo.copyright).font(Drop.mono(10)).foregroundStyle(.tertiary).padding(.top, 8)
            }
            .font(Drop.display(11.5, .regular))
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .rollUp(delay: 0.36, blurs: false)
        }
        .padding(.horizontal, 32)
        .padding(.top, 20)
        .padding(.bottom, 38)
        .frame(width: 520)
        .background {
            ZStack {
                GlassBackground(material: .hudWindow)
                (scheme == .dark ? Color.black.opacity(0.22) : Color.white.opacity(0.25))
            }
            .ignoresSafeArea()
        }
    }
}
