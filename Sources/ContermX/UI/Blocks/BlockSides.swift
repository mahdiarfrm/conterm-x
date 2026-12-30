import AppKit
import CxCore
import SwiftUI

/// A list, and beside it what there is to see of the row that is selected. In a
/// narrow pane that is below the list, and in a small one it isn't shown. Of a
/// row that was opened it has all the room, until one goes back to the list.
struct BlockSides<Content: View>: View {
    @ObservedObject var model: BlockModel
    @ViewBuilder let list: Content
    /// What the list has of the room, as it was last left.
    @AppStorage("conterm.blocks.listShare", store: InstanceState.defaults) private var usual = 0.45
    /// Beside lines of a text, of which much has to be seen.
    @AppStorage("conterm.blocks.listShare.changes", store: InstanceState.defaults) private var narrow = 0.34
    @State private var began: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var hasChanges: Bool { model.closer?.view.changes != nil }
    private var share: Double {
        get { hasChanges ? narrow : usual }
        nonmutating set { if hasChanges { narrow = newValue } else { usual = newValue } }
    }

    enum Place { case beside, below, none }
    static func place(in size: CGSize) -> Place {
        if size.width >= Theme.ui(520) { return .beside }
        return size.height >= Theme.ui(380) && size.width >= Theme.ui(200) ? .below : .none
    }

    var body: some View {
        GeometryReader { room in
            let place = Self.place(in: room.size), fills = model.fills && model.closer != nil
            let closer = place == .none && !fills ? nil : model.closer
            let all = place == .beside ? room.size.width : room.size.height
            let part = fills ? 0 : closer == nil ? all : max(Theme.ui(150), min(all - Theme.ui(180), all * share))
            let layout = place == .beside ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            layout {
                // It keeps its width: narrower, its rows would be laid out anew on the way.
                list.frame(width: place == .beside ? max(part, Theme.ui(150)) : nil, height: place == .beside ? nil : max(part, Theme.ui(150)))
                    .frame(width: place == .beside ? part : nil, height: place == .beside ? nil : part, alignment: place == .beside ? .trailing : .bottom)
                    .clipped()
                    .opacity(fills ? 0 : 1)
                    .allowsHitTesting(!fills)
                    .accessibilityHidden(fills)
                if let closer {
                    if !fills { divider(place, all) }
                    BlockCloser(model: model, closer: closer)
                        .transition(.move(edge: place == .beside ? .trailing : .bottom).combined(with: .opacity))
                }
            }
            .animation(reduceMotion ? nil : Theme.Spring.snappy, value: closer == nil)
            .animation(reduceMotion ? nil : Theme.Spring.snappy, value: fills)
        }
        .clipped()
    }

    private func divider(_ place: Place, _ all: CGFloat) -> some View {
        let isBeside = place == .beside
        return Rectangle().fill(Color.primary.opacity(0.12))
            .frame(width: isBeside ? 1 : nil, height: isBeside ? nil : 1)
            .overlay {
                Color.clear.contentShape(.rect)
                    .frame(width: isBeside ? 9 : nil, height: isBeside ? nil : 9)
                    .onHover { $0 ? (isBeside ? NSCursor.resizeLeftRight : .resizeUpDown).push() : NSCursor.pop() }
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { d in
                            let from = began ?? share
                            began = from
                            share = min(0.8, max(0.2, from + (isBeside ? d.translation.width : d.translation.height) / max(all, 1)))
                        }
                        .onEnded { _ in began = nil })
            }
            // Over the list, which would take the pointer's half of it.
            .zIndex(1)
            .accessibilityHidden(true)
    }
}

private extension BlockView {
    /// Text or rows are here what they would be among several things: the one
    /// list with a table and a selection is the block's own.
    var asParts: [Part] {
        guard known.isEmpty else { return known }
        return text.map { [Part(.text, text: $0)] } ?? rows.map { [Part(.rows, rows: $0)] } ?? []
    }
}

/// The closer look itself, a view as the block's own is.
private struct BlockCloser: View {
    @ObservedObject var model: BlockModel
    let closer: BlockModel.Closer

    var body: some View {
        let v = closer.view
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Theme.ui(8)) {
                if model.fills { GlassButton(symbol: "chevron.left", help: "Back to the list (esc)", size: Glass.chip) { model.shrink() }.paneChip() }
                VStack(alignment: .leading, spacing: Theme.ui(1)) {
                    Text(v.title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                    if let d = v.detail { Text(d).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).font(.system(size: Theme.ui(11))) }
                }
                Spacer(minLength: 0)
                // What it has of its own to do, or else what the rows have.
                let rows = model.selectedRows, row = rows.count == 1 ? rows[0].id : nil
                let actions = v.actions ?? BlockView.Action.common(to: rows)
                if !actions.isEmpty {
                    HStack(spacing: Theme.ui(2)) {
                        ForEach(actions.numbered, id: \.id) { _, a in
                            BlockActionButton(action: a) { model.perform(a, on: v.actions == nil ? row : nil) }
                        }
                    }
                    .padding(.horizontal, Theme.ui(3))
                    .paneChip()
                    .fixedSize()
                }
            }
            .padding(.horizontal, Theme.ui(14)).padding(.top, Theme.ui(8)).padding(.bottom, Theme.ui(8))
            if !v.asParts.isEmpty { BlockParts(model: model, parts: v.asParts, links: v.links != false, fills: true).id(closer.row) }
            else {
                VStack(spacing: Theme.ui(10)) {
                    Image(systemName: BlockView.symbol(v.icon) ?? "square.stack").font(.system(size: Theme.ui(34), weight: .light)).foregroundStyle(.tertiary)
                    if let note = v.note { Text(note).foregroundStyle(.secondary).multilineTextAlignment(.center) }
                }
                .padding(Theme.ui(20)).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .font(.system(size: Theme.ui(12.5)))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Preview of \(v.title)")
    }
}
