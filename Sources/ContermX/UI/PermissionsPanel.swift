import AppKit
import Combine
import SwiftUI

/// What the shells may do on this Mac, beside System Settings, which stays in
/// sight below: what is to be allowed is dragged there from here.
@MainActor
final class PermissionsPanel {
    static let shared = PermissionsPanel()
    private var window: UtilityWindow?
    private var tint: AnyCancellable?

    func show() {
        let win = window ?? make()
        window = win
        if !win.isVisible, let view = win.contentViewController?.view {
            view.layoutSubtreeIfNeeded()
            win.setContentSize(view.fittingSize)
            win.center()
        }
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func make() -> UtilityWindow {
        let win = UtilityWindow(contentRect: .zero, styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        win.isReleasedWhenClosed = false
        win.title = "Permissions"
        win.titleVisibility = .hidden
        win.titlebarAppearsTransparent = true
        win.isMovableByWindowBackground = true
        win.level = .floating
        win.contentViewController = NSHostingController(rootView: PermissionsView())
        tint = (NSApp.delegate as? AppDelegate)?.prefs.$lightGlass
            .sink { [weak win] in win?.appearance = NSAppearance(named: $0 ? .aqua : .darkAqua) }
        return win
    }
}

private struct PermissionsView: View {
    /// The list that was opened last, which the icon goes into.
    @State private var asking: Permissions.Pane?

    var body: some View {
        VStack(spacing: 18) {
            PermissionIcon(size: 88)
            Text("Permissions").font(.system(size: 24, weight: .bold))
            Text(asking == nil || asking == .notifications
                 ? "macOS asks you what the programs in your terminals may do. None of this is needed to use Conterm X."
                 : "Drag the icon above into the list in System Settings, then turn it on. It is listed as **cxd**: the server your shells belong to, and not the app.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(minHeight: 50, alignment: .top)
            PermissionRows(asking: $asking).padding(14)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .padding(.horizontal, 24)
        .padding(.top, 38)
        .padding(.bottom, 24)
        .frame(width: 440)
        .animation(Theme.Spring.snappy, value: asking)
    }
}

/// The app's icon, to be dragged into a list of System Settings. What lands
/// there is the server, which macOS holds responsible for the shells.
struct PermissionIcon: View {
    let size: CGFloat
    @ObservedObject private var permissions = Permissions.shared

    var body: some View {
        let image = Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: size, height: size)
        if let program = permissions.program {
            image
                .onDrag { NSItemProvider(contentsOf: program) ?? NSItemProvider() } preview: { image }
                .help("Drag into the list in System Settings")
                .accessibilityLabel("The server, cxd. Drag it into the list in System Settings")
        } else {
            image.accessibilityHidden(true)
        }
    }
}

/// What macOS may be asked to let the shells do, and how it stands.
struct PermissionRows: View {
    /// The list that was opened last, which the icon goes into.
    @Binding var asking: Permissions.Pane?
    @ObservedObject private var permissions = Permissions.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
                row(.files, "externaldrive", "Full Disk Access", "Open files in protected folders, such as Mail, Safari and backups.", permissions.access?.files)
                Divider().padding(.leading, 42)
                row(.screen, "rectangle.dashed.badge.record", "Screen Recording", "Lets programs and agents take pictures of the screen.", permissions.access?.screen)
                Divider().padding(.leading, 42)
                row(.notifications, "bell.badge", "Notifications", "Tells you when an agent has finished or needs you.", nil)
            if permissions.isUnknown {
                Text("The server that is running is of an earlier version and can't tell what is allowed.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .onAppear { permissions.start() }
        .onDisappear { permissions.stop() }
    }

    private func row(_ pane: Permissions.Pane, _ symbol: String, _ title: String, _ note: String, _ allowed: Bool?) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(.secondary).frame(width: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.semibold)
                Text(note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if allowed == true {
                Label("Allowed", systemImage: "checkmark.circle.fill").foregroundStyle(.secondary).transition(.scale.combined(with: .opacity))
            } else {
                Button(allowed == nil ? "Open…" : "Allow…") {
                    asking = pane
                    pane.open()
                }
            }
        }
        .accessibilityElement(children: .contain)
        .animation(Theme.Spring.snappy, value: allowed)
    }
}
