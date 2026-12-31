import CxCore
import SwiftUI

/// Rows that lead to pages, each with how its page looked last.
struct PageCards: View {
    @ObservedObject var model: BlockModel
    let rows: [BlockView.Row]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: Theme.ui(170), maximum: Theme.ui(260)), spacing: Theme.ui(14), alignment: .top)], alignment: .leading, spacing: Theme.ui(16)) {
            ForEach(rows) { Card(model: model, row: $0) }
        }
    }

    private struct Card: View {
        @ObservedObject var model: BlockModel
        let row: BlockView.Row
        @State private var isOver = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: Theme.ui(11), style: .continuous)
            Button { model.open(row) } label: {
                VStack(alignment: .leading, spacing: Theme.ui(7)) {
                    ZStack {
                        shape.fill(.primary.opacity(0.055))
                        // One of another machine was never kept.
                        if model.host == nil, let p = row.page, let image = PagePictures.image(for: p) {
                            Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                        } else {
                            Image(systemName: BlockView.symbol(row.icon) ?? "globe").font(.system(size: Theme.ui(22), weight: .light)).foregroundStyle(.tertiary)
                        }
                    }
                    .aspectRatio(1.6, contentMode: .fit).clipShape(shape)
                    .overlay { shape.stroke(.primary.opacity(isOver ? 0.4 : 0.12), lineWidth: 1) }
                    VStack(alignment: .leading, spacing: Theme.ui(1)) {
                        Text(row.title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                        if let d = row.detail { Text(d).font(.system(size: Theme.ui(11))).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle) }
                    }
                    .padding(.horizontal, Theme.ui(3))
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain).onHover { isOver = $0 }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isOver)
            .contextMenu { ForEach((row.actions ?? []).numbered, id: \.id) { _, a in Button(a.title) { model.perform(a) } } }
            .accessibilityElement(children: .ignore).accessibilityLabel([row.title, row.detail].compactMap { $0 }.joined(separator: ", ")).accessibilityAddTraits(.isButton)
            .accessibilityAction { model.open(row) }
        }
    }
}
