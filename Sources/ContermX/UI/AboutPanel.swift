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
        if !win.isVisible { centre(win) }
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
        return win
    }

    /// Over the middle of the terminal in front, or of the screen without
    /// one, and never past the screen's edges. The content is measured first:
    /// until then the window has no size to centre.
    private func centre(_ win: NSWindow) {
        if let view = win.contentViewController?.view {
            view.layoutSubtreeIfNeeded()
            win.setContentSize(view.fittingSize)
        }
        let behind = (NSApp.delegate as? AppDelegate)?.frontTerminal?.window
        let over = behind.flatMap { $0.isVisible && !$0.isMiniaturized ? $0 : nil }
        guard let screen = (over?.screen ?? NSScreen.main)?.visibleFrame else { return win.center() }
        win.setFrameOrigin(Self.origin(of: win.frame.size, over: over?.frame ?? screen, in: screen))
    }

    static func origin(of size: CGSize, over r: CGRect, in screen: CGRect) -> CGPoint {
        CGPoint(x: min(max(r.midX - size.width / 2, screen.minX), max(screen.minX, screen.maxX - size.width)).rounded(),
                y: min(max(r.midY - size.height / 2, screen.minY), max(screen.minY, screen.maxY - size.height)).rounded())
    }
}

private struct AboutView: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        VStack(spacing: 26) {
            VStack(spacing: 14) {
                AppIconImage(size: 112).rollUp(delay: 0)
                VStack(spacing: 6) {
                    WelcomeWordmark(style: WelcomeColor.wordmark(scheme == .light), height: 62).rollUp(delay: 0.06)
                    Text("A terminal whose shells outlive its windows.")
                        .font(Drop.display(13, .regular))
                        .foregroundStyle(.secondary)
                        .rollUp(delay: 0.18)
                }
            }
            HStack(alignment: .top, spacing: 34) {
                DropFact(label: "Version", value: AppInfo.version, mono: true)
                DropFact(label: "libghostty", value: AppInfo.libghostty, mono: true)
                if let engine = AppInfo.engine { DropFact(label: "Server", value: engine, mono: true) } else { DropFact(label: "Core build", value: AppInfo.coreBuild) }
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
                Text(AppInfo.copyright).font(Drop.mono(10)).foregroundStyle(.secondary).padding(.top, 8)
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
