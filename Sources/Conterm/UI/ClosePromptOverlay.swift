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
        PromptPanel(title: isQuit ? "Quit Conterm X?" : "Close this window?",
                    message: prompt.message, icon: true) {
            VStack(alignment: .leading, spacing: 3) {
                if offersChoice {
                    Toggle(choiceTitle, isOn: $state.closePromptRestore)
                        .toggleStyle(.checkbox)
                        .font(Drop.display(12, .regular))
                }
                Text(choiceDetail)
                    .font(Drop.display(11, .regular))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    // Under the checkbox's title, not its box.
                    .padding(.leading, offersChoice ? 20 : 0)
            }
        } buttons: {
            DropButton(title: "Cancel", fills: true) { state.answerClosePrompt(confirmed: false) }
            DropButton(title: isQuit ? "Quit" : "Close", prominent: true, fills: true) {
                state.answerClosePrompt(confirmed: true)
            }
        }
    }
}
