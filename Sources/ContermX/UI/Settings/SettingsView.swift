import SwiftUI

/// Settings, laid out as System Settings is: the pages down the left, the
/// chosen one as a grouped form on the right.
struct SettingsView: View {
    @ObservedObject var model: SettingsModel

    var body: some View {
        HStack(spacing: 0) {
            SettingsSidebar(model: model)
                .frame(width: 215)
            Divider()
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(model.page.label).font(.title2.weight(.semibold))
                    Spacer()
                    GlassButton(symbol: "xmark", help: "Close (esc)", size: 28) { model.close() }
                }
                .padding(.leading, 34)
                .padding(.trailing, 18)
                .frame(height: 52)
                ScrollViewReader { proxy in
                    model.page.content
                        .formStyle(.settings)
                        .scrollContentBackground(.hidden)
                        .contentMargins(.top, 0, for: .scrollContent)
                        .id(model.page.id)
                        .task(id: model.target) {
                            guard let target = model.target else { return }
                            // The page may have been put up in this same pass.
                            await Task.yield()
                            proxy.scrollTo(target, anchor: .center)
                            model.target = nil
                        }
                }
            }
        }
        .frame(maxWidth: 780, maxHeight: 600)
        .environmentObject(model)
        .glassPanel()
        .padding(.horizontal, 24)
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
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search", text: $model.query)
                    .textFieldStyle(.plain)
                    .onSubmit {
                        if let first = results.first { selection.wrappedValue = .setting(first.id) }
                    }
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(.primary.opacity(0.08), in: Capsule())
            .padding(.horizontal, 12)
            .padding(.top, 14)
            .padding(.bottom, 6)
            list
        }
        .onChange(of: model.query) { _, _ in found = nil }
    }

    private var list: some View {
        List(selection: selection) {
            if model.query.isEmpty {
                ForEach(SettingsPage.groups, id: \.self) { group in
                    Section {
                        ForEach(group) { page in
                            Label { Text(page.label).foregroundStyle(.primary) } icon: { Image(systemName: page.symbol) }
                                .tag(Row.page(page))
                                // The list's own selection is paler than light glass.
                                .listRowBackground(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(.primary.opacity(model.page == page ? 0.12 : 0))
                                        .padding(.horizontal, 10))
                        }
                    }
                }
            } else {
                ForEach(results) { entry in
                    Label {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(entry.title).foregroundStyle(.primary)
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
        .background(PlainSelection())
        .scrollContentBackground(.hidden)
        .overlay {
            if !model.query.isEmpty, results.isEmpty {
                Text("No settings found").foregroundStyle(.secondary)
            }
        }
    }
}

/// Turns off the list's own selection, whose corners can't be set; the rows
/// draw theirs.
private struct PlainSelection: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        DispatchQueue.main.async {
            var above = view.superview
            while let next = above {
                if let table = Self.table(in: next) { return table.selectionHighlightStyle = .none }
                above = next.superview
            }
        }
    }

    private static func table(in view: NSView) -> NSTableView? {
        view as? NSTableView ?? view.subviews.lazy.compactMap { table(in: $0) }.first
    }
}
