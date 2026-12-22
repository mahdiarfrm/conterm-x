import SwiftUI

/// Names a session, open or detached. The tab rename's panel and focus path.
struct SessionRenameOverlay: View {
    @EnvironmentObject var state: AppState
    let target: AppState.SessionRename
    @State private var name: String
    @FocusState private var focused: Bool

    init(target: AppState.SessionRename) {
        self.target = target
        _name = State(initialValue: target.label ?? "")
    }

    var body: some View {
        DropSurface(cornerRadius: 28, bevel: 14, sceneDim: Float(RenameOverlay.dim),
                    formDelay: 0.08) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 8) {
                    DropEyebrow("Rename session")
                    Spacer()
                    DropIconButton(symbol: "xmark", help: "Cancel (esc)") {
                        state.cancelRenameSession()
                    }
                }
                DropNameField(placeholder: target.title, text: $name, focused: $focused,
                              onSubmit: { state.commitRenameSession(name) },
                              onExit: { state.cancelRenameSession() })
                HStack(spacing: 8) {
                    Text("Leave empty to use the tab's title")
                        .font(Drop.display(11, .regular))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    DropButton(title: "Cancel") { state.cancelRenameSession() }
                    DropButton(title: "Rename", prominent: true) { state.commitRenameSession(name) }
                }
            }
            .padding(24)
            .frame(width: 440)
        }
        .onAppear {
            DispatchQueue.main.async { focused = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { focused = true }
        }
    }
}
