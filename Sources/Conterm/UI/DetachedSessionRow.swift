import CxCore
import SwiftUI

/// A session with no window, in the palette's Sessions list.
struct DetachedSessionRow: View {
    let session: Cx.SessionInfo
    let isFocused: Bool
    let onEnd: () -> Void

    private var running: Bool { (session.live ?? 0) > 0 }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            // Keeps the icons in line with the rows above, which carry a
            // tab-group bar here.
            Color.clear.frame(width: 2.5, height: 26)
            ZStack {
                Circle()
                    .fill(isFocused ? Theme.accent.opacity(0.22) : Theme.stroke)
                    .frame(width: 32, height: 32)
                Image(systemName: running ? "macwindow.badge.plus" : "moon.zzz")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(isFocused ? Theme.accent : Theme.textSecondary)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(session.name)
                    .font(Drop.display(15, .medium))
                    .foregroundStyle(Theme.textPrimary)
                    .lineLimit(1)
                Text("\(DetachedSessions.summary(session)) · \(friendlyDirLabel(for: session.cwd))")
                    .font(.system(size: 11, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                    .lineLimit(1)
            }
            Spacer()
            if (session.attached ?? 0) > 0 {
                Text("in use elsewhere")
                    .font(Drop.mono(9.5, .medium))
                    .foregroundStyle(Theme.textSecondary)
            } else {
                Text(session.updated, format: .relative(presentation: .numeric, unitsStyle: .narrow))
                    .font(Drop.mono(9.5, .medium))
                    .foregroundStyle(Theme.textSecondary)
            }
            Button(action: onEnd) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(5)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("End session")
            .accessibilityLabel("End session \(session.name)")
            .opacity(isFocused ? 1 : 0)
        }
        .paletteRow(isFocused: isFocused)
    }
}

extension CommandPalette {
    var filteredDetached: [Cx.SessionInfo] {
        detached.rows.filter { DetachedSessions.matches($0, query) }
    }

    /// Below the open panes; focus runs on from theirs, so `offset` is their
    /// count.
    @ViewBuilder
    func detachedSection(offset: Int) -> some View {
        let rows = filteredDetached
        if !rows.isEmpty {
            HStack(spacing: 7) {
                Text("Detached")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.textPrimary)
                Text("· \(rows.count)")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.top, 10)
            .padding(.bottom, 4)
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, s in
                let index = offset + i
                DetachedSessionRow(session: s, isFocused: index == state.paletteFocusedIndex) {
                    confirmEnd(s)
                }
                .id("ses-\(index)")
                .onTapGesture { open(s) }
                .onHover { hovering in
                    if hovering && state.paletteHoverArmed { state.paletteFocusedIndex = index }
                }
                .contextMenu {
                    Button("Open in New Window") { open(s) }
                    // A lone shell has no record to hold a name.
                    if s.panes != [s.id] {
                        Button("Rename…") {
                            state.togglePalette()
                            DispatchQueue.main.async {
                                state.beginRenameSession(.init(id: s.id, label: s.label, title: s.title))
                            }
                        }
                    }
                    Divider()
                    Button("End Session…", role: .destructive) { confirmEnd(s) }
                }
            }
        }
    }

    func open(_ s: Cx.SessionInfo) {
        state.togglePalette()
        (NSApp.delegate as? AppDelegate)?.openSession(s)
    }

    /// Asked only when something is still running in it.
    private func confirmEnd(_ s: Cx.SessionInfo) {
        let end = {
            CxServer.end(s.id, panes: s.panes)
            SessionStore.forgetSent(s.id)
        }
        guard (s.live ?? 0) > 0 else { end(); detached.refresh(); clampFocus(); return }
        state.togglePalette()
        DropAlert(topic: "Sessions", title: "End “\(s.name)”?",
                  message: "\(DetachedSessions.summary(s)). Anything running in it stops.",
                  tone: .bad, buttons: ["End Session", "Cancel"]).ask { if $0 == 0 { end() } }
    }
}
