import CxCore
import SwiftUI

/// A session with no window, in the palette's Sessions list.
struct DetachedSessionRow: View {
    let session: Cx.SessionInfo
    let isFocused: Bool
    let onEnd: () -> Void

    private var running: Bool { (session.live ?? 0) > 0 }

    private var phase: AgentStatus.Phase {
        switch session.agent?.phase {
        case .attention: .attention
        case .working: .working
        case .ready: .ready
        case nil: .idle
        }
    }

    var body: some View {
        PaletteLine(symbol: running ? "macwindow.badge.plus" : "moon.zzz", title: session.name,
                    detail: "\(friendlyDirLabel(for: session.cwd)) · \(DetachedSessions.size(session))") {
            HStack(spacing: 12) {
                PaletteAgentState(phase: phase)
                if (session.attached ?? 0) > 0 {
                    Text("In use elsewhere")
                } else {
                    Text(session.updated, format: .relative(presentation: .numeric, unitsStyle: .narrow))
                }
                if isFocused {
                    Button(action: onEnd) {
                        Image(systemName: "xmark")
                            .font(.system(size: 11, weight: .medium))
                            .padding(5)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("End session")
                    .accessibilityLabel("End session \(session.name)")
                }
            }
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
            PaletteSectionCaption(text: "Detached")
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
