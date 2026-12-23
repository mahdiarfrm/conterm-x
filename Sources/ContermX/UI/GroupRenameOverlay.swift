import AppKit
import SwiftUI

/// Tab-group editor: name, color, delete.
struct GroupRenameOverlay: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var tabGroups: TabGroupStore
    let groupID: UUID

    @State private var name: String
    @State private var colorKey: String

    init(groupID: UUID) {
        self.groupID = groupID
        // Read current name + color from the shared store synchronously
        // at view init so the field starts populated.
        let g = TabGroupStore.shared.group(id: groupID)
        _name = State(initialValue: g?.name ?? "")
        _colorKey = State(initialValue: g?.colorKey ?? TabGroup.colorKeys[0])
    }

    var body: some View {
        PromptPanel(title: "Edit Group") {
            VStack(alignment: .leading, spacing: 14) {
                DropNameField(placeholder: "Name", text: $name,
                              onSubmit: commit,
                              onExit: { state.cancelRenameGroup() })
                colorPicker
            }
        } buttons: {
            DropButton(title: "Delete", tint: Drop.bad, fills: true, action: deleteGroup)
            DropButton(title: "Cancel", fills: true) { state.cancelRenameGroup() }
            DropButton(title: "Save", prominent: true, fills: true, action: commit)
        }
        .onChange(of: colorKey) { _, key in
            tabGroups.setColor(groupID, key: key)
        }
    }

    private var colorPicker: some View {
        HStack(spacing: 0) {
            ForEach(TabGroup.colorKeys, id: \.self) { key in
                let isSel = key == colorKey
                Button { colorKey = key } label: {
                    Circle()
                        .fill(TabGroup.color(forKey: key))
                        .frame(width: 18, height: 18)
                        .padding(4)
                        .overlay(Circle().strokeBorder(
                            Color.primary.opacity(isSel ? 0.7 : 0), lineWidth: 2))
                        .contentShape(Circle())
                }
                .buttonStyle(.press)
                .help(key.capitalized)
                .accessibilityLabel(key.capitalized)
                .accessibilityAddTraits(isSel ? .isSelected : [])
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func commit() {
        state.commitRenameGroup(name)
    }

    /// Delete the group AND clean up any tab.groupID references to
    /// it across all windows so no tab ends up pointing at a
    /// nonexistent group.
    private func deleteGroup() {
        let gid = groupID
        tabGroups.delete(gid)
        if let appDelegate = NSApp.delegate as? AppDelegate {
            for wc in appDelegate.windows {
                for t in wc.state.tabs where t.groupID == gid {
                    tabGroups.assign(t, to: nil)
                }
            }
        }
        // Close the overlay.
        withAnimation(Theme.Spring.snappy) {
            state.renameGroupID = nil
        }
        state.focusActiveSurface()
    }
}
