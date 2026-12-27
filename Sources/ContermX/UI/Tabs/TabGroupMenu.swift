import SwiftUI

/// A tab's "Group" submenu.
struct TabGroupMenu: View {
    @ObservedObject var tab: Tab
    @EnvironmentObject var state: AppState
    @EnvironmentObject var tabGroups: TabGroupStore

    var body: some View {
        Menu("Group") {
            // Existing groups → "Move to X" with their colored bullet.
            if !tabGroups.groups.isEmpty {
                ForEach(tabGroups.groups) { g in
                    Button {
                        tabGroups.assign(tab, to: g.id)
                    } label: {
                        Label("Move to “\(g.name)”",
                              systemImage: "circle.fill")
                            .foregroundStyle(TabGroup.color(forKey: g.colorKey))
                    }
                }
                Divider()
            }
            // Always offer "New Group" — creates the group AND
            // assigns this tab to it.
            Button("New Group from This Tab") {
                let g = tabGroups.create()
                tabGroups.assign(tab, to: g.id)
            }
            if let gid = tab.groupID, tabGroups.group(id: gid) != nil {
                Divider()
                Button("Edit Group…") {
                    state.beginRenameGroup(gid)
                }
                Button("Remove from Group") {
                    tabGroups.assign(tab, to: nil)
                }
            }
        }
    }
}
