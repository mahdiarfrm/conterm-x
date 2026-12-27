import CxCore
import SwiftUI

struct PluginsPage: View {
    @ObservedObject private var plugins = PluginsModel.shared
    @State private var address = ""
    @State private var path = ""
    @State private var removing: InstalledPlugin?

    var body: some View {
        Form {
            if let refusal = plugins.refusal {
                Section { Text(refusal).foregroundStyle(.secondary) }
            } else {
                install
                if let offer = plugins.offer { asks(offer) }
                list
            }
        }
        .onAppear { plugins.refresh() }
        .confirmationDialog("Remove \(removing?.name ?? "")?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } })) {
            Button("Remove", role: .destructive) { removing.map(plugins.remove) }
        } message: { Text("Its open blocks can't go on without it. What they hold stays with their sessions.") }
    }

    private var install: some View {
        Section {
            LabeledContent {
                HStack(spacing: 8) {
                    if plugins.doing != nil { ProgressView().controlSize(.small) }
                    Button("Look…") { plugins.look(at: words(address), path: words(path).isEmpty ? nil : words(path)) }
                        .disabled(words(address).isEmpty || plugins.doing != nil)
                }
            } label: { SettingLabel(.installPlugin, "From a git repository. You see what it asks for before anything is installed.") }
            .id(SettingsEntry.ID.installPlugin)
            TextField("Address", text: $address, prompt: Text(verbatim: "Address, such as https://…"))
            TextField("Folder in it", text: $path, prompt: Text("Folder in the repository, if the plugin isn't at its top"))
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if let problem = plugins.problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Drop.warn).textSelection(.enabled) }
                if let note = plugins.note { Text(note) }
                Link("Plugins others have made", destination: URL(string: "https://mahdiarfrm.github.io/conterm-x/guide/find-plugins.html")!)
            }
            .font(.callout)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// What is asked is what `cx` holds the plugin to, word for word.
    private func asks(_ o: PluginsModel.Offer) -> some View {
        Section(o.isUpdate ? "Update \(o.plugin.name)?" : "Install \(o.plugin.name)?") {
            LabeledContent { Text(o.plugin.commit.prefix(10)).monospaced().textSelection(.enabled) } label: {
                Text(o.plugin.about)
                Text([o.from, o.path].compactMap { $0 }.joined(separator: ", in "))
            }
            if o.plugin.asks.isEmpty {
                Label("It only draws its own view, and asks for nothing more.", systemImage: "checkmark")
            }
            ForEach(o.plugin.asks, id: \.self) { need in
                Label { Text("It could \(need.about)") } icon: {
                    Image(systemName: need == .run ? "exclamationmark.triangle" : "hand.raised").foregroundStyle(need == .run ? Drop.warn : .secondary)
                }
            }
            HStack {
                Spacer()
                Button("Cancel") { plugins.decline() }
                Button(o.isUpdate ? "Allow and Update" : o.plugin.asks.isEmpty ? "Install" : "Allow and Install") { plugins.accept() }
                    .buttonStyle(.borderedProminent)
            }
            .disabled(plugins.doing != nil)
        }
    }

    private var list: some View {
        Section("Installed") {
            if plugins.installed.isEmpty { Text("None yet.").foregroundStyle(.secondary) }
            ForEach(plugins.installed, id: \.name) { p in
                LabeledContent {
                    HStack(spacing: 8) {
                        Button("Update") { plugins.update(p) }
                        Button("Remove…", role: .destructive) { removing = p }
                    }
                    .disabled(plugins.doing != nil)
                } label: {
                    Text(p.name)
                    Text(p.about)
                    Text(p.allowed.isEmpty ? "May only draw its own view" : "May " + p.allowed.map(\.about).joined(separator: "; "))
                    Text("\(p.from) at \(p.commit.prefix(10))").textSelection(.enabled)
                }
            }
        }
    }

    private func words(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
}
