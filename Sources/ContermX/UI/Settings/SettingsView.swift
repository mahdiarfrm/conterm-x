import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var prefs: Preferences
    @ObservedObject var model: SettingsModel

    var body: some View {
        NavigationSplitView {
            SettingsSidebar(model: model)
                .toolbar(removing: .sidebarToggle)
                .navigationSplitViewColumnWidth(min: 200, ideal: 215, max: 260)
        } detail: {
            ScrollViewReader { proxy in
                model.page.content
                    .formStyle(.grouped)
                    // The tint is part of it because the title bar keeps its
                    // old colours, and the title vanishes, until the page
                    // under it is replaced.
                    .id("\(model.page.id) \(prefs.lightGlass)")
                    .task(id: model.target) {
                        guard let target = model.target else { return }
                        // The page may have been put up in this same pass.
                        await Task.yield()
                        proxy.scrollTo(target, anchor: .center)
                        model.target = nil
                    }
            }
            .navigationTitle(model.page.label)
        }
        .preferredColorScheme(prefs.lightGlass ? .light : .dark)
    }
}

private struct SettingsSidebar: View {
    @ObservedObject var model: SettingsModel

    private enum Row: Hashable {
        case page(SettingsPage), setting(SettingsEntry.ID)
    }
    @State private var found: SettingsEntry.ID?

    private var results: [SettingsEntry] {
        SettingsEntry.search(model.query, in: SettingsEntry.available)
    }

    private var selection: Binding<Row?> {
        Binding(
            get: { model.query.isEmpty ? .page(model.page) : found.map(Row.setting) },
            set: { row in
                switch row {
                case .page(let page): model.page = page
                case .setting(let id):
                    found = id
                    model.open(.entry(id))
                case nil: break
                }
            })
    }

    var body: some View {
        List(selection: selection) {
            if model.query.isEmpty {
                ForEach(SettingsPage.allCases) { page in
                    Label(page.label, systemImage: page.symbol).tag(Row.page(page))
                }
            } else {
                ForEach(results) { entry in
                    Label {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(entry.title)
                            Text(entry.page.label).font(.caption).foregroundStyle(.secondary)
                        }
                    } icon: {
                        Image(systemName: entry.symbol)
                    }
                    .tag(Row.setting(entry.id))
                }
            }
        }
        .listStyle(.sidebar)
        .overlay {
            if !model.query.isEmpty, results.isEmpty {
                Text("No settings found").foregroundStyle(.secondary)
            }
        }
        .searchable(text: $model.query, placement: .sidebar, prompt: "Search")
        .onSubmit(of: .search) {
            if let first = results.first { selection.wrappedValue = .setting(first.id) }
        }
        .onChange(of: model.query) { _, _ in found = nil }
    }
}
