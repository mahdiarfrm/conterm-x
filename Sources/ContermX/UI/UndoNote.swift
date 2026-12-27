import SwiftUI

/// Says that a tab, a pane or a session was closed, for as long as it can come
/// back.
struct UndoNote: View {
    @ObservedObject var closes: UndoClose
    @ObservedObject private var sessions = ClosedSessions.shared
    /// Closed in this window, and not in another that shares the undoing.
    var isOurs: (UndoClose.Closed) -> Bool = { _ in true }
    /// Whether this window speaks for those that are gone.
    var isFront: () -> Bool = { false }
    let undo: () -> Void
    @Environment(\.accessibilityReduceMotion) private var still

    private var last: (id: String, name: String)? {
        let own = closes.closed.last
        if let session = sessions.closed.last, session.at > own?.at ?? .distantPast {
            return isFront() ? (session.id, "Session") : nil
        }
        return own.flatMap { isOurs($0) ? ($0.id.uuidString, $0.isTab ? "Tab" : "Pane") : nil }
    }

    var body: some View {
        let last = last
        ZStack(alignment: .bottom) {
            if let last {
                HStack(spacing: Theme.ui(8)) {
                    PaneNote(text: "\(last.name) closed") {
                        Image(systemName: "xmark")
                            .font(.system(size: Theme.ui(10), weight: .semibold))
                            .frame(width: Theme.ui(14))
                    }
                    Button(action: undo) {
                        HStack(spacing: Theme.ui(5)) {
                            Text("Undo").foregroundStyle(.primary)
                            Text("⇧⌘T").foregroundStyle(.secondary)
                        }
                        .font(.system(size: Theme.ui(11), weight: .medium))
                        .padding(.horizontal, Theme.ui(10))
                        .frame(height: Glass.chip)
                        .paneChip()
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.press)
                    .accessibilityLabel("Undo close")
                }
                .fixedSize()
                .id(last.id)
                // Over the pane's own note of a copy, which lasts a second.
                .padding(.bottom, Glass.gap + 14 + Glass.chip + Glass.gap)
                .transition(still ? .opacity : .asymmetric(
                    insertion: .offset(y: 22).combined(with: .scale(scale: 0.6)).combined(with: .opacity),
                    removal: .offset(y: 8).combined(with: .opacity)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .animation(still ? .default : Theme.Spring.bouncy, value: last?.id)
        .onChange(of: closes.closed.count + sessions.closed.count) { before, now in
            guard now > before, let last = self.last else { return }
            AccessibilityNotification.Announcement("\(last.name) closed. Shift Command T brings it back.").post()
        }
    }
}
