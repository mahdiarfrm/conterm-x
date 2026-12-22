import SwiftUI

struct ShortcutsPage: View {
    private static let groups: [(title: String, items: KeyValuePairs<String, String>)] = [
        ("Tabs and windows", [
            "New window": "⌘N",
            "New tab": "⌘T",
            "Close pane or tab": "⌘W",
            "Jump to tab 1–9": "⌘1 … ⌘9",
            "Next or previous tab": "⌘⇧]  ⌘⇧[",
            "Minimize window": "⌘M",
        ]),
        ("Panes", [
            "Split right": "⌘D",
            "Split down": "⌘⇧D",
            "Focus pane 1–9": "⌥1 … ⌥9",
        ]),
        ("Terminal", [
            "Previous prompt": "⌘↑",
            "Next prompt": "⌘↓",
            "Search scrollback": "⌘F",
        ]),
        ("Panels", [
            "Command palette": "⌘K",
            "Agents": "⌘⇧A",
            "Favorites": "⌘⇧K",
            "Run in all terminals": "⌘⇧I",
            "Settings": "⌘,",
            "Close a panel": "esc",
        ]),
        ("In the command palette", [
            "Move selection": "↑ ↓",
            "Switch suggestion": "← →",
            "Run selection": "↩",
            "Delete favorite": "⌘⌫",
        ]),
    ]

    var body: some View {
        Form {
            ForEach(Self.groups, id: \.title) { group in
                Section(group.title) {
                    ForEach(group.items, id: \.key) { item in
                        LabeledContent(item.key) { Text(item.value) }
                    }
                }
            }
        }
    }
}
