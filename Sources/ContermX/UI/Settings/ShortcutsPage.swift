import SwiftUI

struct ShortcutsPage: View {
    private static let groups: [(title: String, items: KeyValuePairs<String, String>)] = [
        ("Tabs and windows", [
            "New window": "⌘N",
            "New tab": "⌘T",
            "Close pane or tab": "⌘W",
            "Undo closing it": "⌘⇧T",
            "Jump to tab 1–9": "⌘1 … ⌘9",
            "Next or previous tab": "⌘⇧]  ⌘⇧[",
            "Minimize window": "⌘M",
        ]),
        ("Panes", [
            "Split right": "⌘D",
            "Split down": "⌘⇧D",
            "Focus pane 1–9": "⌥1 … ⌥9",
            "Go to the pane beside": "⌘⌥← → ↑ ↓",
            "Resize panes": "⌘⌃← → ↑ ↓",
            "Fill the tab, or go back": "⌘⇧↩",
        ]),
        ("Terminal", [
            "Previous prompt": "⌘↑",
            "Next prompt": "⌘↓",
            "Search scrollback": "⌘F",
        ]),
        ("Panels", [
            "Command palette": "⌘K",
            "Go to a session or machine": "⌘⇧O",
            "Show all tabs": "⌘⇧\\",
            "Agents": "⌘⇧A",
            "Favorites": "⌘⇧K",
            "Run in all terminals": "⌘⇧I",
            "Settings": "⌘,",
            "Close a panel": "esc",
        ]),
        ("In the command palette", [
            "Move selection": "↑ ↓",
            "Run selection": "↩",
            "Delete favorite": "⌘⌫",
        ]),
    ]

    @EnvironmentObject private var prefs: Preferences

    var body: some View {
        Form {
            Section("From any app") {
                LabeledContent("Quick terminal") { Text(prefs.quickTerminal ? prefs.quickTerminalKey.label : "Off") }
            }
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
