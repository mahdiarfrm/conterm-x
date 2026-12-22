import SwiftUI

/// Names a session, open or detached.
struct SessionRenameOverlay: View {
    @EnvironmentObject var state: AppState
    let target: AppState.SessionRename
    @State private var name: String

    init(target: AppState.SessionRename) {
        self.target = target
        _name = State(initialValue: target.label ?? "")
    }

    var body: some View {
        PromptPanel(title: "Rename Session", message: "Leave it empty to use the tab's title.") {
            DropNameField(placeholder: target.title, text: $name,
                          onSubmit: { state.commitRenameSession(name) },
                          onExit: { state.cancelRenameSession() })
        } buttons: {
            DropButton(title: "Cancel", fills: true) { state.cancelRenameSession() }
            DropButton(title: "Rename", prominent: true, fills: true) { state.commitRenameSession(name) }
        }
    }
}
