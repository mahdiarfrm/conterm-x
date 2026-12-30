import AppKit
import CxCore
import SwiftUI

extension BlockView.Row {
    /// One that is read, and not only known by its name: it has all its lines.
    var isNote: Bool { group != nil || text != nil }
}

/// The cells of rows that are more than a name.
extension BlockTable {
    /// What the rows below it have in common.
    final class Heading: NSTableCellView {
        private let title = NSTextField(labelWithString: "")
        init() {
            super.init(frame: .zero)
            title.font = .systemFont(ofSize: Theme.ui(11), weight: .semibold)
            title.textColor = .secondaryLabelColor
            title.translatesAutoresizingMaskIntoConstraints = false
            addSubview(title)
            NSLayoutConstraint.activate([
                title.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.ui(7)),
                title.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Theme.ui(4)),
            ])
            textField = title
        }
        required init?(coder: NSCoder) { nil }
        func show(_ s: String) { title.stringValue = s }
    }

    /// A title of several lines with more below it, laid out by hand: the table
    /// has to know how high it is before there is a cell.
    final class Note: NSTableCellView {
        private let icon = NSImageView(), mark = NSButton(), name = Note.label(Note.nameFont, most: 4), text = Note.label(Note.textFont, most: 3), detail = NSTextField(labelWithString: "")
        var onMark: (() -> Void)?
        /// An agent is at it, which looks here as it does everywhere.
        private var motion: NSView?, moving: DotFigure?

        private static let nameFont = NSFont.systemFont(ofSize: Theme.ui(12.5)), textFont = NSFont.systemFont(ofSize: Theme.ui(11.5))
        private static let detailFont = NSFont.monospacedDigitSystemFont(ofSize: Theme.ui(11.5), weight: .regular)
        private static let left = Theme.ui(30), right = Theme.ui(6), edge = Theme.ui(5), gap = Theme.ui(1.5)
        /// A field of the system draws this far in from its sides.
        private static let inset = 2.0
        private static func label(_ font: NSFont, most: Int) -> NSTextField {
            let f = NSTextField(wrappingLabelWithString: "")
            f.isSelectable = false
            f.font = font
            f.maximumNumberOfLines = most
            f.cell?.truncatesLastVisibleLine = true
            return f
        }
        /// Never seen: they tell how high the others have to be. A line that has a
        /// fraction of a point too little is not drawn at all.
        private static let nameRule = label(nameFont, most: 4), textRule = label(textFont, most: 3)

        init() {
            super.init(frame: .zero)
            text.textColor = .secondaryLabelColor
            detail.font = Self.detailFont; detail.textColor = .secondaryLabelColor; detail.alignment = .right
            let size = NSImage.SymbolConfiguration(pointSize: Theme.ui(12.5), weight: .regular)
            icon.contentTintColor = .secondaryLabelColor
            icon.symbolConfiguration = size
            icon.setAccessibilityElement(false)
            mark.isBordered = false
            mark.contentTintColor = .secondaryLabelColor
            mark.symbolConfiguration = size
            mark.imagePosition = .imageOnly
            mark.refusesFirstResponder = true
            mark.target = self
            mark.action = #selector(marked)
            for v in [icon, mark, name, text, detail] { addSubview(v) }
            textField = name
        }
        required init?(coder: NSCoder) { nil }
        override var isFlipped: Bool { true }
        @objc private func marked() { onMark?() }

        func show(_ r: BlockView.Row) {
            let image = BlockView.symbol(r.icon).flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: r.marking?.title) }
            icon.image = image
            mark.image = image
            mark.isHidden = r.marking == nil
            let figure: DotFigure? = switch r.icon { case "working": .sphere; case "testing": .check; default: nil }
            if figure != moving {
                moving = figure
                motion?.removeFromSuperview()
                motion = figure.map { NSHostingView(rootView: DotMotion($0, size: Theme.ui(16))) }
                motion.map(addSubview)
            }
            icon.isHidden = r.marking != nil || motion != nil
            mark.toolTip = r.marking?.title
            mark.setAccessibilityLabel(r.marking?.title)
            name.stringValue = r.title
            // What is ticked off steps back.
            name.textColor = r.icon == "circle-check" ? .secondaryLabelColor : .labelColor
            text.stringValue = r.text ?? ""
            text.isHidden = r.text?.isEmpty != false
            detail.stringValue = r.detail ?? ""
            needsLayout = true
        }

        private struct Place { var name: CGRect, text: CGRect, detail: CGRect, height: CGFloat }
        private static func high(_ s: String, _ rule: NSTextField, _ width: CGFloat) -> CGFloat {
            guard !s.isEmpty else { return 0 }
            rule.stringValue = s
            rule.preferredMaxLayoutWidth = width
            return rule.intrinsicContentSize.height.rounded(.up)
        }
        private static func place(_ title: String, _ more: String, _ detail: String, in width: CGFloat) -> Place {
            var d = detail.isEmpty ? 0 : (detail as NSString).size(withAttributes: [.font: detailFont]).width.rounded(.up) + 2 * inset
            // Half of it says nothing, and the title is what it is about.
            if width - left - right - d < Theme.ui(110) { d = 0 }
            let w = max(width - left - right - (d > 0 ? d + Theme.ui(8) : 0), 1)
            let n = high(title, nameRule, w + inset), wide = max(width - left - right, 1), t = high(more, textRule, wide + inset)
            let line = NSLayoutManager().defaultLineHeight(for: nameFont), small = NSLayoutManager().defaultLineHeight(for: detailFont)
            return Place(name: .init(x: left - inset, y: edge, width: w + inset, height: n),
                         text: .init(x: left - inset, y: edge + n + gap, width: wide + inset, height: t),
                         detail: .init(x: width - right - d, y: edge + (nameFont.ascender - detailFont.ascender).rounded(), width: d, height: max(small, min(line, small + 2))),
                         height: max(edge * 2 + n + (t > 0 ? gap + t : 0), Theme.ui(26)))
        }
        static func height(of r: BlockView.Row, in width: CGFloat) -> CGFloat { place(r.title, r.text ?? "", r.detail ?? "", in: width).height }

        override func layout() {
            super.layout()
            let p = Self.place(name.stringValue, text.stringValue, detail.stringValue, in: bounds.width)
            name.frame = p.name
            text.frame = p.text
            detail.frame = p.detail
            detail.isHidden = p.detail.width == 0
            let line = NSLayoutManager().defaultLineHeight(for: Self.nameFont), side = Theme.ui(22)
            // In the middle of the first line, however many follow.
            let c = CGRect(x: Theme.ui(3), y: Self.edge + (line - side) / 2, width: side, height: side)
            icon.frame = c
            mark.frame = c
            motion?.frame = c.insetBy(dx: Theme.ui(3), dy: Theme.ui(3))
        }
    }
}
