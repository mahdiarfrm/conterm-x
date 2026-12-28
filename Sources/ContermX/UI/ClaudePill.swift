import SwiftUI

/// The agent in a pane and what it wants, for as long as it runs: quiet
/// while it is ready, a small turning mark while it works, filled with
/// colour when it needs you.
struct AgentPill: View {
    let status: AgentStatus
    /// Room for the mark only, in a narrow pane.
    var compact = false

    private var working: Bool { status.phase == .working }
    private var attention: Bool { status.phase == .attention }

    var body: some View {
        HStack(spacing: Theme.ui(6)) {
            AgentMark(tool: status.tool, size: Theme.ui(16), onFill: attention)
            if !compact {
                Text(status.label)
                    .font(.system(size: Theme.ui(12), weight: attention ? .semibold : .medium))
                    .monospacedDigit()
                    .foregroundStyle(attention ? .primary : .secondary)
                    .lineLimit(1)
                    .fixedSize()
                    .contentTransition(.numericText())
            }
            if working {
                if let percent = status.progress {
                    ProgressMark(color: .secondary, percent: percent)
                } else {
                    DotSphere(size: Theme.ui(16))
                }
            }
        }
        .padding(.horizontal, Theme.ui(11))
        .frame(height: Glass.chip)
        .paneChip(tint: attention ? Glass.attention : nil)
        .contentShape(Capsule())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(status.label)
    }
}
