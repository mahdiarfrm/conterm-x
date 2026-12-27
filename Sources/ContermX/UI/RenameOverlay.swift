import SwiftUI

struct RenameOverlay: View {
    @EnvironmentObject var state: AppState
    let tab: Tab
    @State private var name: String
    private let automatic: String

    init(tab: Tab) {
        self.tab = tab
        automatic = TabName(tab, own: false).main
        _name = State(initialValue: tab.customTitle ? tab.title : "")
    }

    var body: some View {
        PromptPanel(title: "Rename Tab", message: "Leave it empty to name it after what is in it.") {
            DropNameField(placeholder: automatic, text: $name,
                          onSubmit: { state.commitRename(name) },
                          onExit: { state.cancelRename() })
        } buttons: {
            DropButton(title: "Cancel", fills: true) { state.cancelRename() }
            DropButton(title: "Rename", prominent: true, fills: true) { state.commitRename(name) }
        }
    }
}
