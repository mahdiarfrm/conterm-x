import SwiftUI

struct RenameOverlay: View {
    @EnvironmentObject var state: AppState
    let tab: Tab
    @State private var name: String

    init(tab: Tab) {
        self.tab = tab
        _name = State(initialValue: tab.title)
    }

    var body: some View {
        PromptPanel(title: "Rename Tab") {
            DropNameField(placeholder: "Name", text: $name,
                          onSubmit: { state.commitRename(name) },
                          onExit: { state.cancelRename() })
        } buttons: {
            DropButton(title: "Cancel", fills: true) { state.cancelRename() }
            DropButton(title: "Rename", prominent: true, fills: true) { state.commitRename(name) }
        }
    }
}
