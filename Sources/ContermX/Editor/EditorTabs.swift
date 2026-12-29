import AppKit
import CxNvim
import SwiftUI

/// The row at the top: Neovim's tab pages, or what the user has in its place,
/// such as a row of open files.
enum EditorTabRow {
    case none
    /// Nothing is set for it: the app's own.
    case plain
    /// As Neovim would draw it, with a style for every number in the cells.
    case drawn([NvimScreen.Cell], [Int: NvimStyle])

    @MainActor func height(_ p: EditorPainter) -> CGFloat {
        switch self {
        case .none: 0
        case .plain: EditorTabs.height
        case .drawn: p.font.cellSize.height
        }
    }

    /// From pieces of text, each with its style.
    init(_ v: NvimValue) {
        var cells: [NvimScreen.Cell] = [], styles: [Int: NvimStyle] = [:]
        for (i, p) in v.list.enumerated() {
            styles[i] = NvimStyle(p[1])
            cells += EditorText.cells(p[0].text ?? "", i, from: cells.count)
        }
        self = .drawn(cells, styles)
    }
}

/// The tab pages, when there are several and the user has nothing else there.
struct EditorTabs: View {
    static let height: CGFloat = 32
    struct Item: Equatable, Identifiable { var id: Int, name: String }

    /// The names of files, and of two that are the same the folder too.
    static func items(_ all: [(id: Int, name: String)]) -> [Item] {
        let files = all.map { ($0.name as NSString).lastPathComponent }
        return all.enumerated().map { i, t in
            let folder = ((t.name as NSString).deletingLastPathComponent as NSString).lastPathComponent
            let isShared = files.filter { $0 == files[i] }.count > 1 && !folder.isEmpty
            return Item(id: t.id, name: isShared ? folder + "/" + files[i] : files[i])
        }
    }

    final class Model: ObservableObject {
        @Published var items: [Item] = []
        @Published var current = 0
        @Published var isDark = true
        var onPick: (Int) -> Void = { _ in }
        var onClose: (Int) -> Void = { _ in }
    }
    @ObservedObject var model: Model
    @State private var hovered: Int?

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                HStack(spacing: 4) { ForEach(model.items) { tab($0).id($0.id) } }.frame(height: Self.height)
            }
            .scrollIndicators(.never)
            .onChange(of: model.current, initial: true) { _, new in reader.scrollTo(new) }
        }
        .environment(\.colorScheme, model.isDark ? .dark : .light)
        .accessibilityElement(children: .contain).accessibilityLabel("Tab pages")
    }

    private func tab(_ t: Item) -> some View {
        let isCurrent = t.id == model.current
        return HStack(spacing: 4) {
            Text(t.name).lineLimit(1).truncationMode(.middle).frame(maxWidth: 220)
            Button { model.onClose(t.id) } label: {
                Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).frame(width: 16, height: 16).contentShape(Circle())
            }
            .buttonStyle(.plain).foregroundStyle(.secondary)
            .opacity(hovered == t.id ? 1 : 0)
            .help("Close").accessibilityLabel("Close \(t.name)")
        }
        .font(.system(size: 12, weight: isCurrent ? .medium : .regular))
        .foregroundStyle(isCurrent ? .primary : .secondary)
        .padding(.leading, 12).padding(.trailing, 6).frame(height: 24)
        .glassFill(isCurrent, hovering: hovered == t.id)
        .contentShape(Capsule())
        .onHover { hovered = $0 ? t.id : hovered == t.id ? nil : hovered }
        .onTapGesture { model.onPick(t.id) }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
    }
}
