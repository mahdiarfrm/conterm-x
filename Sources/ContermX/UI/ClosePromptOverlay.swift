import SwiftUI

/// The question asked before a window closes or the app quits, in the
/// window it concerns: what will be ended, whether to restore the
/// session next launch, and the two answers. Esc cancels and Return
/// confirms (routed by the app delegate's key monitor, since the terminal
/// holds first responder).
struct ClosePromptOverlay: View {
    @EnvironmentObject var state: AppState
    let prompt: AppState.ClosePrompt

    private var isQuit: Bool { prompt.kind == .quit }
    /// Closing a window can always leave its shells with the server; coming
    /// back at the next launch is only for the copy that holds the session.
    private var keepsShells: Bool { !isQuit && CxServer.toolPath != nil }
    private var offersChoice: Bool { keepsShells || InstanceState.ownsSession }
    private var choiceTitle: String {
        if keepsShells { return "Keep its shells running" }
        return "Restore tabs and panes on next launch"
    }
    private var choiceDetail: String {
        if keepsShells { return "Reopen the session from Sessions in ⌘K. Turned off, everything in it ends." }
        return InstanceState.ownsSession
            ? "Layout, working directories and scrollback come back as they are."
            : AppDelegate.sessionOwnedElsewhere
    }

    var body: some View {
        QuestionCard(topic: isQuit ? "Quit" : "Close window", tint: Drop.warn,
                     title: isQuit ? "Quit Conterm X?" : "Close this window?", message: prompt.message) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(offersChoice ? choiceTitle : "Tabs and panes won't be restored")
                        .font(Drop.display(12.5, .medium))
                    Text(choiceDetail)
                        .font(Drop.display(11, .regular))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if offersChoice {
                    Toggle(choiceTitle, isOn: $state.closePromptRestore)
                        .toggleStyle(.drop)
                        .labelsHidden()
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .dropWell(18)
        } buttons: {
            DropButton(title: "Cancel") { state.answerClosePrompt(confirmed: false) }
            DropButton(title: isQuit ? "Quit" : "Close", prominent: true, tint: .red) {
                state.answerClosePrompt(confirmed: true)
            }
        }
    }
}

/// A question the app asks, on a wide drop: what it is about, the question
/// itself rolling up, what follows from it, and the answers at the right.
struct QuestionCard<Content: View, Buttons: View>: View {
    let topic: String
    var tint: Color? = nil
    let title: String
    let message: String
    @ViewBuilder let content: Content
    /// The default last.
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DropEyebrow(topic, tint: tint)
                .rollUp(delay: 0)
                .padding(.bottom, 9)
            RollUpText(title, font: Drop.title(24), color: Theme.textPrimary, startDelay: 0.04, step: 0.02)
            Text(message)
                .font(Drop.display(12.5, .regular))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
                .rollUp(delay: 0.14)
            content
                .padding(.top, 22)
                .rollUp(delay: 0.20, blurs: false)
            HStack(spacing: 10) {
                Text("esc  ·  ↩")
                    .font(Drop.mono(10))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
                Spacer()
                buttons
            }
            .padding(.top, 24)
            .rollUp(delay: 0.26, blurs: false)
        }
        .padding(.horizontal, 32)
        .padding(.top, 34)
        .padding(.bottom, 30)
        .frame(width: 470)
        .glassPanel(corner: 40)
    }
}
