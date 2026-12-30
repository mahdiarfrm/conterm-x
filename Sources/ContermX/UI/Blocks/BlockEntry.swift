import AppKit
import CxCore
import SwiftUI

/// Where one writes below the list of a block: the next thing for it, or what
/// an action has asked for.
struct BlockEntry: View {
    @ObservedObject var model: BlockModel
    let field: BlockView.Entry
    /// How high the text is, of which only so much is shown.
    @State private var height = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isEmpty: Bool { model.written.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var most: CGFloat { Theme.ui(150) }
    private var subject: String? { model.asking?.row.flatMap { id in model.view?.rows?.first { $0.id == id }?.title } }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.ui(6)) {
            if let asked = model.asking {
                HStack(spacing: Theme.ui(6)) {
                    Text(asked.action.title).fontWeight(.medium).fixedSize()
                    Text(subject ?? "").foregroundStyle(.secondary).lineLimit(1)
                    Spacer(minLength: 0)
                    Button { model.leaveWriting() } label: { Image(systemName: "xmark").font(.system(size: Theme.ui(9.5), weight: .semibold)) }
                        .buttonStyle(.plain).foregroundStyle(.secondary).help("Leave it (esc)").accessibilityLabel("Leave It")
                }
                .font(.system(size: Theme.ui(11.5)))
                .transition(.opacity)
            }
            HStack(alignment: .bottom, spacing: Theme.ui(8)) {
                ScrollView {
                    WritingField(text: model.written, label: model.asking?.action.title ?? field.title, size: 12.5, comesForward: false,
                                 type: { model.written = $0 }, finish: model.finishWriting, cancel: model.leaveWriting, above: above, take: take)
                        .onGeometryChange(for: Double.self) { $0.size.height } action: { height = $0 }
                }
                .scrollDisabled(height <= most)
                .frame(height: min(max(height, Theme.ui(16)), most))
                .overlay(alignment: .topLeading) {
                    if model.written.isEmpty {
                        Text(model.asking?.action.title ?? field.title).foregroundStyle(.tertiary).allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                Button(action: model.finishWriting) { Image(systemName: "arrow.up.circle.fill").font(.system(size: Theme.ui(16))) }
                    .buttonStyle(.plain).foregroundStyle(isEmpty ? .tertiary : .primary).disabled(isEmpty)
                    .frame(height: Theme.ui(16))
                    .help("\(model.asking == nil ? "Add" : model.asking!.action.title) (↩), a new line with ⇧↩").accessibilityLabel("Send")
            }
            .font(.system(size: Theme.ui(12.5)))
        }
        .padding(.horizontal, Theme.ui(12)).padding(.vertical, Theme.ui(9))
        // It ends where the pane does, and is round with it.
        .background(.primary.opacity(0.07), in: .rect(cornerRadius: max(Glass.paneCorner - Self.margin, Theme.ui(8)), style: .continuous))
        .padding(Self.margin)
        .animation(reduceMotion ? nil : Theme.Spring.snappy, value: model.asking)
    }
    private static var margin: CGFloat { 8 }

    private func above() -> Bool {
        guard !model.rows.isEmpty else { return false }
        if model.selection.isEmpty { model.selection = model.rows.last.map { [$0.id] } ?? [] }
        model.onTurn?(true)
        return true
    }
    /// Files, and a picture that is none yet. What was copied as text stays text,
    /// whatever else its app has put beside it.
    private func take(_ pb: NSPasteboard) -> Bool {
        guard let drop = model.view?.drop, pb.string(forType: .string) == nil || pb.availableType(from: [Cargo.type]) != nil || pb.canReadObject(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]),
              let cargo = Cargo.read(pb) else { return false }
        model.take(cargo, into: drop, moving: false)
        return true
    }
}
