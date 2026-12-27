import AppKit
import CxCore
import SwiftUI

/// A view of several parts, one below the other. A page that is all there is
/// fills the pane.
struct BlockParts: View {
    @ObservedObject var model: BlockModel
    let parts: [BlockView.Part]
    var links = true
    let press: (BlockView.Action) -> Void

    var body: some View {
        if parts.count == 1, parts[0].kind == BlockView.Kind.page.rawValue, parts[0].height == nil {
            PagePart(model: model, part: parts[0], margin: 14)
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.ui(14)) {
                    ForEach(Array(parts.enumerated()), id: \.offset) { _, p in part(p) }
                }
                .padding(Theme.ui(14)).frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.system(size: Theme.ui(12.5)))
        }
    }

    @ViewBuilder private func part(_ p: BlockView.Part) -> some View {
        VStack(alignment: .leading, spacing: Theme.ui(6)) {
            if p.title != nil || p.detail != nil, p.kind != BlockView.Kind.field.rawValue {
                HStack(spacing: Theme.ui(8)) {
                    if let t = p.title { Text(t).fontWeight(.semibold).accessibilityAddTraits(.isHeader) }
                    Spacer(minLength: 0)
                    if let d = p.detail { Text(d).foregroundStyle(.secondary).monospacedDigit() }
                }
                .lineLimit(1)
            }
            switch BlockView.Kind(rawValue: p.kind) {
            case .text: Text(p.text ?? "").font(.system(size: Theme.ui(12), design: .monospaced)).textSelection(.enabled)
            case .prose: ProsePart(text: p.text ?? "", links: links)
            case .image: ImagePart(model: model, part: p)
            case .page: PagePart(model: model, part: p, margin: 0).frame(height: p.height ?? 280).clipShape(.rect(cornerRadius: Theme.ui(10), style: .continuous))
            case .rows: rows(p.rows ?? [])
            case .meter: ProgressView(value: p.value ?? 0).tint(.primary).accessibilityLabel(p.title ?? "")
            case .field: FieldPart(model: model, part: p)
            case nil: EmptyView()
            }
        }
    }

    private func rows(_ all: [BlockView.Row]) -> some View {
        VStack(spacing: 0) {
            ForEach(all) { r in
                let isUsed = r.isUsed
                Button { model.open(r) } label: {
                    HStack(spacing: Theme.ui(8)) {
                        if let s = BlockView.symbol(r.icon) { Image(systemName: s).foregroundStyle(.secondary).frame(width: Theme.ui(18)) }
                        Text(r.title).truncationMode(.middle)
                        Spacer(minLength: Theme.ui(8))
                        if let d = r.detail { Text(d).foregroundStyle(.secondary).monospacedDigit().layoutPriority(-1) }
                    }
                    .lineLimit(1).frame(minHeight: Theme.ui(24)).contentShape(.rect)
                }
                .buttonStyle(.plain).allowsHitTesting(isUsed)
                .contextMenu { ForEach(Array((r.actions ?? []).enumerated()), id: \.offset) { _, a in Button(a.title) { press(a) } } }
            }
        }
    }
}

private struct ProsePart: View {
    let text: String, links: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: Theme.ui(6)) {
            ForEach(Array(BlockProse.read(text).enumerated()), id: \.offset) { _, b in
                switch b {
                case .heading(let n, let s):
                    Text(BlockProse.inline(s, links: links)).font(.system(size: Theme.ui(n == 1 ? 17 : n == 2 ? 14.5 : 12.5), weight: .semibold))
                        .padding(.top, Theme.ui(2)).accessibilityAddTraits(.isHeader)
                case .item(let s, let mark, let depth):
                    HStack(alignment: .firstTextBaseline, spacing: Theme.ui(6)) {
                        Text(mark).foregroundStyle(.secondary).monospacedDigit()
                        Text(BlockProse.inline(s, links: links))
                    }
                    .padding(.leading, Theme.ui(CGFloat(depth) * 14))
                case .code(let s):
                    Text(s).font(.system(size: Theme.ui(11.5), design: .monospaced)).padding(Theme.ui(8)).frame(maxWidth: .infinity, alignment: .leading)
                        .background(.primary.opacity(0.06), in: .rect(cornerRadius: Theme.ui(8), style: .continuous))
                case .paragraph(let s): Text(BlockProse.inline(s, links: links))
                }
            }
        }
        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }
}

private struct FieldPart: View {
    @ObservedObject var model: BlockModel
    let part: BlockView.Part
    @State private var typed: String?
    var body: some View {
        TextField(part.title ?? "", text: .init(get: { typed ?? part.typed ?? "" }, set: { typed = $0 }), prompt: part.title.map { Text($0) })
            .textFieldStyle(.plain).padding(.horizontal, Theme.ui(10)).frame(height: Theme.ui(28))
            .background(.primary.opacity(0.07), in: .rect(cornerRadius: Theme.ui(8), style: .continuous))
            .onSubmit {
                guard let c = part.call, let into = part.into else { return }
                model.call(.init(c.method, c.filled(into, typed ?? part.typed ?? "")))
                typed = nil
            }
    }
}

private struct PagePart: View {
    @ObservedObject var model: BlockModel
    let part: BlockView.Part, margin: Int
    /// The address here of a server on the block's machine.
    @State private var near: URL?
    @State private var problem: String?

    private var source: BlockPage.Source? {
        if let h = part.html { return .html(h) }
        if model.host != nil, part.ownPort != nil { return near.map { .address($0) } }
        return part.address.map { .address($0) }
    }
    var body: some View {
        ZStack {
            if let source {
                BlockPage(source: source, about: part.about ?? "", state: model.state, version: part.version, margin: margin, call: { try await model.result(of: .init($0, $1)) },
                          open: { u in FarFiles.open(u.absoluteString, from: model.host) { model.say("\($0). \($1)") } })
            } else if let problem {
                VStack(spacing: Theme.ui(8)) {
                    Text(problem).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("Try Again") { reach() }
                }
                .padding(Theme.ui(20))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: part.url, initial: true) { near = nil; reach() }
    }
    private func reach() {
        problem = nil
        guard let host = model.host, let port = part.ownPort, let there = part.address else { return }
        FarFiles.forward("localhost", port, on: host) { r in
            guard part.address == there else { return }
            switch r {
            case .success(let base):
                var c = URLComponents(url: there, resolvingAgainstBaseURL: false)
                c?.host = "localhost"; c?.port = base.port
                near = c?.url
            case .failure(let e): problem = e.description
            }
        }
    }
}

private struct ImagePart: View {
    @ObservedObject var model: BlockModel
    let part: BlockView.Part
    @State private var image: NSImage?
    @State private var problem: String?

    /// Another when the picture may be.
    private var key: String {
        guard let f = part.file else { return part.data ?? "" }
        let changed = model.host == nil ? (try? FileManager.default.attributesOfItem(atPath: f)[.modificationDate] as? Date)?.timeIntervalSince1970 : nil
        return "\(f) \(part.version ?? "") \(changed ?? 0)"
    }
    var body: some View {
        Group {
            if let image {
                Image(nsImage: image).resizable().scaledToFit()
                    .frame(maxWidth: image.size.width, maxHeight: min(image.size.height, part.height ?? 420), alignment: .leading)
                    .clipShape(.rect(cornerRadius: Theme.ui(10), style: .continuous))
            } else if let problem { Label(problem, systemImage: "photo").foregroundStyle(.secondary) }
            else { Color.clear.frame(height: Theme.ui(60)) }
        }
        .accessibilityLabel(part.about ?? "")
        .task(id: key) {
            do {
                let d = try await FarFiles.picture(part, on: model.host)
                guard !Task.isCancelled else { return }
                image = NSImage(data: d)
                problem = image == nil ? "This is no image" : nil
            } catch { image = nil; problem = error.localizedDescription }
        }
    }
}
