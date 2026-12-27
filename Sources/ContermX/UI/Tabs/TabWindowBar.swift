import CxCore
import SwiftUI

/// The top row of a window that shows one tab: the tab, by which it is dragged
/// back, the session it is part of, and the way back.
struct TabWindowBar: View {
    @EnvironmentObject var state: AppState
    @ObservedObject var tab: Tab
    @ObservedObject var home: AppState

    /// What is between the top of the window and its panes, as under the tab
    /// bar: a tab that moves over finds the same room.
    private static var top: CGFloat { GlassTabBar.topInset + Glass.bar + 2 + 4 }
    static func windowSize(panes: CGSize) -> CGSize {
        CGSize(width: panes.width + 2 * Glass.gap, height: panes.height + top + Glass.gap)
    }

    var body: some View {
        GlassGroup {
            HStack(spacing: Glass.gap) {
                Pill(tab: tab, tree: tab.paneTree)
                Spacer(minLength: Glass.gap)
                if let name = home.sessionBarName {
                    Text(name)
                        .font(.system(size: Theme.ui(11.5), weight: .medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.trailing, Theme.ui(4))
                }
                Button { (NSApp.delegate as? AppDelegate)?.bringBack(tab, to: home) } label: {
                    Text("Bring Back")
                        .font(.system(size: Theme.ui(12), weight: .medium))
                        .padding(.horizontal, Theme.ui(13))
                        .frame(height: Glass.bar)
                        .contentShape(Capsule())
                }
                .buttonStyle(.press)
                .glassBubble()
                .fixedSize()
                .help("Put the tab back in its window")
            }
        }
        .padding(.trailing, Glass.gap)
        .frame(height: Glass.bar)
        .modifier(BesideLights())
        .padding(.top, GlassTabBar.topInset)
    }

    /// As wide as its name, which changes with the panes and what they run.
    private struct Pill: View {
        let tab: Tab
        @ObservedObject var tree: PaneTree

        var body: some View { if let pane = tree.activePane { Named(tab: tab, pane: pane) } }

        struct Named: View {
            @EnvironmentObject var tabGroups: TabGroupStore
            @ObservedObject var tab: Tab
            @ObservedObject var pane: Pane

            var body: some View {
                TabBubble(tab: tab, width: min(max(TabBubble.idealWidth(tab), TabWidths.least * 2), TabWidths.most),
                          tint: tabGroups.group(id: tab.groupID).map { TabGroup.color(forKey: $0.colorKey) })
                    .background(WindowDragBlocker())
            }
        }
    }
}

/// Room for the traffic lights, which a full screen window hides.
struct BesideLights: ViewModifier {
    @EnvironmentObject var state: AppState
    @State private var fullScreen = false

    func body(content: Content) -> some View {
        content
            .padding(.leading, fullScreen ? Glass.gap : 94)
            // The window may have been there before what it shows now.
            .onAppear { fullScreen = state.ownWindow?.styleMask.contains(.fullScreen) == true }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didEnterFullScreenNotification)) { if isOurs($0) { fullScreen = true } }
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.willExitFullScreenNotification)) { if isOurs($0) { fullScreen = false } }
    }

    private func isOurs(_ n: Notification) -> Bool { state.ownWindow.map { $0 === n.object as? NSWindow } ?? false }
}

/// Marks a tab that is open in a window of its own.
struct AwayMark: View {
    var size: CGFloat = 11
    var body: some View {
        Image(systemName: "macwindow.on.rectangle").font(.system(size: Theme.ui(size), weight: .medium)).foregroundStyle(.secondary)
    }
}

/// What a window shows in place of a tab that is open in another: where it is,
/// and the two things to do about it.
struct AwayPage: View {
    @ObservedObject var tab: Tab
    @EnvironmentObject var state: AppState

    var body: some View {
        let card = RoundedRectangle(cornerRadius: Theme.paneCorner, style: .continuous)
        VStack(spacing: Theme.ui(18)) {
            VStack(spacing: Theme.ui(5)) {
                AwayMark(size: 26).padding(.bottom, Theme.ui(8))
                PaneNamed(tab: tab, tree: tab.paneTree, brief: true).font(.system(size: Theme.ui(16), weight: .semibold))
                Text("Open in its own window").font(.system(size: Theme.ui(12.5))).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            HStack(spacing: Theme.ui(8)) {
                DropButton(title: "Bring Back") { (NSApp.delegate as? AppDelegate)?.bringBack(tab, to: state) }
                DropButton(title: "Go to Window", prominent: true, tint: Color(white: 0.45)) { state.reveal(tab) }
            }
        }
        .padding(Theme.ui(24))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(card.fill(Color.primary.opacity(0.04)))
        .overlay(card.strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
    }
}
