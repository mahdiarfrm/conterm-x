import SwiftUI

/// Heading of a section in a palette list.
struct PaletteSectionCaption: View {
    var text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, PaletteMetrics.rowInset)
            .padding(.top, 8)
            .padding(.bottom, 4)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The palette of Conterm: a tall field with small type, then low rows.
enum PaletteMetrics {
    static let width: CGFloat = 580
    static let fieldHeight: CGFloat = 74
    static let fieldTextSize: CGFloat = 19
    static let fieldInset: CGFloat = 30
    /// As far from the field's end as from its top and bottom.
    static let tokenInset: CGFloat = (fieldHeight - 34) / 2
    /// Between the field, the suggestions and the list.
    static let gap: CGFloat = 12
    static let corner: CGFloat = 30
    static let panelPadding: CGFloat = 10
    static let rowInset: CGFloat = 16
    static let rowHeight: CGFloat = 42
    static let rowGap: CGFloat = 2
    /// Concentric with the panel.
    static let rowRadius: CGFloat = corner - panelPadding
    static let iconColumn: CGFloat = 38
    static let iconGap: CGFloat = 8
    static let iconSize: CGFloat = 15.5
    static let titleSize: CGFloat = 14
    static let detailSize: CGFloat = 11.5
    static let listMaxHeight: CGFloat = 398
}

/// One of what is used most, in the row between the field and the list.
struct PaletteSuggestion: View {
    let command: Command
    let isFocused: Bool
    let run: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: run) {
            HStack(spacing: 7) {
                CommandIcon(command: command, size: 12).frame(width: 16, height: 16)
                Text(command.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
            }
            // The robot is cut out of its own shape, and goes dim as one.
            .compositingGroup()
            .opacity(isFocused ? 1 : 0.65)
            .padding(.leading, 11)
            .padding(.trailing, 14)
            .frame(height: 32)
            .fixedSize()
            .background(Theme.ink(isFocused ? 0.18 : hovering ? 0.12 : 0.07, strong: isFocused ? 0.34 : 0.16), in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.press)
        .onHover { hovering = $0 }
        .help(command.subtitle ?? command.title)
        .accessibilityAddTraits(isFocused ? .isSelected : [])
    }
}

/// Lays views out in lines, like words.
struct WrappingRow: Layout {
    var spacing: CGFloat = 7

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let spots = place(subviews, in: proposal.width ?? .infinity)
        return CGSize(width: proposal.width ?? spots.map(\.maxX).max() ?? 0, height: spots.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, spot) in zip(subviews, place(subviews, in: bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + spot.minX, y: bounds.minY + spot.minY), proposal: ProposedViewSize(spot.size))
        }
    }

    private func place(_ subviews: Subviews, in width: CGFloat) -> [CGRect] {
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0
        return subviews.map { view in
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { (x, y, line) = (0, y + line + spacing, 0) }
            defer { x += size.width + spacing; line = max(line, size.height) }
            return CGRect(origin: CGPoint(x: x, y: y), size: size)
        }
    }
}

private struct PaletteSelectionKey: EnvironmentKey {
    static let defaultValue: Namespace.ID? = nil
}

extension EnvironmentValues {
    /// Shared by the rows of a palette, so that the mark glides between them.
    var paletteSelection: Namespace.ID? {
        get { self[PaletteSelectionKey.self] }
        set { self[PaletteSelectionKey.self] = newValue }
    }
}

private struct PaletteRow: ViewModifier {
    let isFocused: Bool
    @Environment(\.paletteSelection) private var selection
    @Environment(\.accessibilityReduceMotion) private var still

    func body(content: Content) -> some View {
        content
            .padding(.leading, 6)
            .padding(.trailing, PaletteMetrics.rowInset)
            .frame(minHeight: PaletteMetrics.rowHeight)
            .background {
                if isFocused {
                    let fill = RoundedRectangle(cornerRadius: PaletteMetrics.rowRadius, style: .continuous)
                        .fill(Theme.ink(0.14, strong: 0.3))
                    if let selection, !still { fill.matchedGeometryEffect(id: "row", in: selection) } else { fill }
                }
            }
            .animation(still ? nil : Theme.Spring.snappy, value: isFocused)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isFocused ? [.isButton, .isSelected] : .isButton)
    }
}

struct PaletteListHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

extension View {
    /// A row's height, insets and mark.
    func paletteRow(isFocused: Bool) -> some View { modifier(PaletteRow(isFocused: isFocused)) }

    /// A list's rows: inset in the panel, and measured so it can hug them.
    func paletteList() -> some View {
        padding(PaletteMetrics.panelPadding)
            .background(GeometryReader { geo in
                Color.clear.preference(key: PaletteListHeight.self, value: geo.size.height)
            })
    }
}

/// What every palette row is made of: a plain symbol, a title, a quiet
/// detail under it, and whatever sits at the far end.
struct PaletteLine<Icon: View, Trailing: View>: View {
    let title: String
    var detail: String? = nil
    /// The title is a command or a path.
    var code = false
    @ViewBuilder var icon: Icon
    @ViewBuilder var trailing: Trailing

    var body: some View {
        let detail = detail.flatMap { $0.isEmpty ? nil : $0 }
        HStack(spacing: PaletteMetrics.iconGap) {
            icon.frame(width: PaletteMetrics.iconColumn)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: code ? 13 : PaletteMetrics.titleSize,
                                  design: code ? .monospaced : .default))
                    .truncationMode(code ? .tail : .middle)
                if let detail {
                    Text(detail)
                        .font(.system(size: PaletteMetrics.detailSize))
                        .foregroundStyle(.secondary)
                        .truncationMode(.tail)
                }
            }
            .lineLimit(1)
            Spacer(minLength: 0)
            trailing
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
        }
        .foregroundStyle(.primary)
        .frame(minHeight: PaletteMetrics.rowHeight)
    }
}

extension PaletteLine where Icon == PaletteSymbol {
    init(symbol: String, title: String, detail: String? = nil, code: Bool = false,
         @ViewBuilder trailing: () -> Trailing) {
        self.init(title: title, detail: detail, code: code,
                  icon: { PaletteSymbol(name: symbol) }, trailing: trailing)
    }
}

struct PaletteSymbol: View {
    let name: String
    var size = PaletteMetrics.iconSize

    var body: some View {
        NamedSymbol(name: name)
            .font(.system(size: size))
    }
}

/// What an agent is up to, as a dot and a word.
struct PaletteAgentState: View {
    let phase: AgentStatus.Phase

    var body: some View {
        if let (label, color) = mark {
            HStack(spacing: 5) {
                DropGem(color: color)
                Text(label)
                    .foregroundStyle(phase == .attention ? AnyShapeStyle(color) : AnyShapeStyle(.secondary))
            }
        }
    }

    private var mark: (String, Color)? {
        switch phase {
        case .attention:   ("Needs you", Drop.warn)
        case .working:     ("Working", .secondary)
        case .ready:       ("Ready", Drop.good)
        case .interrupted: ("Stopped", .secondary)
        case .idle:        nil
        }
    }
}

// MARK: - Roll-up reveal

/// Clock-digit reveal: content rises into place out of a blur with a
/// soft settle. Runs once per appearance (guarded against SwiftUI's
/// repeat `onAppear`), and replays each time the view is freshly
/// inserted.
struct RollUpReveal<Content: View>: View {
    let delay: Double
    /// An animated blur is an offscreen pass per view per frame. One title
    /// can afford it; a list of rows or a word's worth of letters arriving
    /// together cannot, and drops frames.
    var blurs = true
    @ViewBuilder var content: Content

    @State private var shown = false
    @State private var ran = false

    var body: some View {
        content
            .blur(radius: shown || !blurs ? 0 : 5)
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 9)
            .onAppear(perform: run)
    }

    private func run() {
        guard !ran else { return }
        ran = true
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return shown = true }
        withAnimation(.spring(response: 0.5, dampingFraction: 0.68).delay(delay)) {
            shown = true
        }
    }
}

extension View {
    /// Reveal this view with the clock-digit roll-up. See `RollUpReveal`.
    func rollUp(delay: Double, blurs: Bool = true) -> some View {
        RollUpReveal(delay: delay, blurs: blurs) { self }
    }
}

/// A label whose characters roll up out of a blur one after another, so
/// the word assembles like rolling clock digits instead of typing out. It
/// breaks into lines like any text.
struct RollUpText: View {
    let text: String
    let font: Font
    let color: Color
    var startDelay: Double = 0.0
    var step: Double = 0.045
    /// Letters come out of a blur. Off by default: a word's worth of
    /// animated blurs at once costs frames.
    var blurs = false

    init(_ text: String, font: Font, color: Color,
         startDelay: Double = 0.0, step: Double = 0.045, blurs: Bool = false) {
        self.text = text
        self.font = font
        self.color = color
        self.startDelay = startDelay
        self.step = step
        self.blurs = blurs
    }

    var body: some View {
        let letters = Array(Self.shortened(text))
        LetterLines(letters: letters) {
            ForEach(Array(letters.enumerated()), id: \.offset) { i, ch in
                Text(String(ch))
                    .font(font)
                    .foregroundStyle(color)
                    .fixedSize()
                    .rollUp(delay: startDelay + Double(i) * step, blurs: blurs)
            }
        }
        // Or it is read a letter at a time.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }

    /// A name can be as long as anyone likes. Its two ends tell the most.
    static func shortened(_ text: String, to most: Int = 120) -> String {
        text.count <= most ? text : text.prefix(most * 2 / 3) + "…" + text.suffix(most / 3 - 1)
    }
}

/// Letters that are views of their own, in lines: broken between words, and in
/// a word only if it is longer than a line, as an address can be.
struct LetterLines: Layout {
    let letters: [Character]
    var spacing: CGFloat = 2

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let spots = place(subviews, in: proposal.width ?? .infinity)
        return CGSize(width: spots.map(\.maxX).max() ?? 0, height: spots.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, spot) in zip(subviews, place(subviews, in: proposal.width ?? bounds.width)) {
            view.place(at: CGPoint(x: bounds.minX + spot.minX, y: bounds.minY + spot.minY), proposal: .unspecified)
        }
    }

    private func place(_ subviews: Subviews, in width: CGFloat) -> [CGRect] {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }, starts = Self.starts(of: letters, widths: sizes.map(\.width), in: width)
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0
        return sizes.enumerated().map { i, size in
            if starts.contains(i) { (x, y, line) = (0, y + line + spacing, 0) }
            defer { x += size.width; line = max(line, size.height) }
            return CGRect(origin: CGPoint(x: x, y: y), size: size)
        }
    }

    /// The letters that a new line begins with, besides the first.
    static func starts(of letters: [Character], widths: [CGFloat], in width: CGFloat) -> Set<Int> {
        var starts: Set<Int> = [], x: CGFloat = 0, i = 0
        while i < letters.count {
            // A space at the end of a line may stand over.
            if letters[i].isWhitespace { x += widths[i]; i += 1; continue }
            let end = letters[i...].firstIndex(where: \.isWhitespace) ?? letters.count
            let word = widths[i..<end].reduce(0, +)
            if x > 0, x + word > width { starts.insert(i); x = 0 }
            if word <= width { x += word; i = end; continue }
            var after = i
            for j in i..<end {
                if x + widths[j] > width, j > i {
                    // Rather behind a mark than in a name.
                    let at = after > i ? after : j
                    starts.insert(at)
                    x = widths[at..<j].reduce(0, +)
                    i = at
                }
                x += widths[j]
                if "@./-_:".contains(letters[j]) { after = j + 1 }
            }
            i = end
        }
        return starts
    }
}

// MARK: - Row primitives

struct Command: Identifiable {
    let id: String
    let icon: String
    /// Optional bundled-asset name. When set, the row renders the
    /// asset as a template image (so it picks up the row's tint) and
    /// the SF Symbol `icon` is ignored. Used for the Cursor brand mark.
    let assetName: String?
    let title: String
    /// Optional quiet detail after the title. Used to
    /// describe what a mode-switching command does ("Connect to a
    /// saved host", "Jump to any pane", …) without cluttering the
    /// primary label with a `—` separator.
    let subtitle: String?
    /// Other words that find it, in lower case: what it was called before,
    /// or what it does.
    let also: String
    /// Why it can't be used now. It is then shown dimmed, with this in place
    /// of the subtitle.
    let unavailable: String?
    let shortcut: String
    let run: () -> Void

    init(id: String, icon: String, assetName: String? = nil,
         title: String, subtitle: String? = nil, also: String = "", unavailable: String? = nil,
         shortcut: String, run: @escaping () -> Void) {
        self.id = id
        self.icon = icon
        self.assetName = assetName
        self.title = title
        self.subtitle = subtitle
        self.also = also
        self.unavailable = unavailable
        self.shortcut = shortcut
        self.run = run
    }

    /// `query` in lower case, as typed in the palette.
    func matches(_ query: String) -> Bool {
        title.lowercased().contains(query) || also.contains(query)
    }
}

struct CommandRow: View {
    let command: Command
    let isFocused: Bool

    var body: some View {
        PaletteLine(title: command.title, detail: command.unavailable ?? command.subtitle) {
            CommandIcon(command: command)
        } trailing: {
            Text(command.shortcut)
        }
        .opacity(command.unavailable == nil ? 1 : 0.5)
        .paletteRow(isFocused: isFocused)
    }
}

/// A command's symbol or brand mark.
struct CommandIcon: View {
    let command: Command
    var size = PaletteMetrics.iconSize

    var body: some View {
        if let asset = command.assetName,
           let templated = Self.bundledTemplateImage(named: asset) {
            Image(nsImage: templated)
                .resizable()
                .interpolation(.high)
                .frame(width: size * 1.15, height: size * 1.15)
        } else if command.icon == RobotGlyph.iconName {
            RobotGlyph(color: .primary, size: size * 1.2)
        } else if command.icon == TerraformMark.iconName {
            TerraformGlyph(color: .primary, size: size * 1.1)
        } else {
            // Always-safe fallback: the SF Symbol. We reach here when
            // the asset can't be loaded — which must NEVER crash.
            PaletteSymbol(name: command.icon, size: size)
        }
    }

    /// Cache of loaded brand-mark images, keyed by asset name. The
    /// value is itself optional so a known-missing asset is remembered
    /// and never re-probed. Without this the icon was reloaded from
    /// disk on EVERY row body re-eval (each arrow-key move re-renders
    /// the focused/unfocused rows), minting a fresh NSImage each time
    /// — SwiftUI then crossfaded the "new" image, which read as the
    /// icon blinking. Main-thread only (SwiftUI body), so a plain
    /// MainActor static is safe.
    @MainActor private static var imageCache: [String: NSImage?] = [:]

    /// Load a bundled PNG as a tintable template image. Returns nil
    /// (never crashes) if it's not present. Cached after first load.
    ///
    /// IMPORTANT: this must not touch SwiftPM's `Bundle.module`. That
    /// accessor `fatalError()`s when it can't resolve the generated
    /// `ContermX_ContermX.bundle`, which is exactly what happens on
    /// AirDropped / quarantined / translocated copies — it crashed the
    /// whole app the instant ⌘K rendered this row. We only ever read
    /// the flat copy in `Bundle.main` (Contents/Resources/<name>.png).
    /// Also used by other rows that carry a brand mark.
    @MainActor
    static func bundledTemplateImage(named name: String) -> NSImage? {
        if let cached = imageCache[name] { return cached }
        let img: NSImage? = {
            guard let url = Bundle.main.url(forResource: name,
                                            withExtension: "png"),
                  let i = NSImage(contentsOf: url) else {
                return nil
            }
            i.isTemplate = true
            return i
        }()
        imageCache[name] = img
        return img
    }
}

// MARK: - Group management row

struct GroupManageRow: View {
    let group: TabGroup
    let tabs: [Tab]
    let isFirst: Bool
    let isLast: Bool
    let onRecolor: () -> Void
    let onRename: (String) -> Void
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onDelete: () -> Void
    let onRemoveTab: (Tab) -> Void

    @State private var hovering = false
    @State private var name: String = ""
    @FocusState private var nameFocused: Bool

    var body: some View {
        let color = TabGroup.color(forKey: group.colorKey)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                // Tap to cycle through the palette.
                Button(action: onRecolor) {
                    Circle()
                        .fill(color)
                        .frame(width: 14, height: 14)
                        .frame(width: PaletteMetrics.iconColumn, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.press)
                .help("Change colour")
                .accessibilityLabel("Change colour")

                // Commits on Enter or when focus leaves, without closing
                // the palette.
                TextField("Group name", text: $name)
                    .textFieldStyle(.plain)
                    .font(.system(size: PaletteMetrics.titleSize))
                    .focused($nameFocused)
                    .onSubmit { commitName() }
                    .onChange(of: nameFocused) { _, focused in
                        if !focused { commitName() }
                    }

                Text("\(tabs.count) tab\(tabs.count == 1 ? "" : "s")")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize()

                HStack(spacing: 2) {
                    iconButton("chevron.up", "Move up", disabled: isFirst, action: onMoveUp)
                    iconButton("chevron.down", "Move down", disabled: isLast, action: onMoveDown)
                    iconButton("trash", "Delete group", action: onDelete)
                }
            }
            .frame(minHeight: PaletteMetrics.rowHeight - 8)

            // The tabs currently in this group, each removable.
            Group {
                if tabs.isEmpty {
                    Text("No tabs. Right-click a session to add one.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(tabs) { tab in
                        HStack(spacing: 6) {
                            Text(tab.title.isEmpty ? "shell" : tab.title)
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                            Spacer(minLength: 4)
                            iconButton("xmark", "Remove from group") { onRemoveTab(tab) }
                        }
                    }
                }
            }
            .padding(.leading, PaletteMetrics.iconColumn + PaletteMetrics.iconGap)
        }
        .padding(.horizontal, PaletteMetrics.rowInset)
        .padding(.vertical, 5)
        .glassFill(false, hovering: hovering,
                   in: RoundedRectangle(cornerRadius: PaletteMetrics.rowRadius, style: .continuous))
        .onHover { hovering = $0 }
        .onAppear { name = group.name }
        .onChange(of: group.name) { _, new in if !nameFocused { name = new } }
    }

    private func commitName() {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        if trimmed.isEmpty { name = group.name }
        else if trimmed != group.name { onRename(trimmed) }
    }

    private func iconButton(_ name: String, _ help: String, disabled: Bool = false,
                            action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: name)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .opacity(disabled ? 0.35 : 1)
                .frame(width: 24, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .disabled(disabled)
        .help(help)
        .accessibilityLabel(help)
    }
}

// MARK: - Sessions row

/// An open pane. Observes it, so an agent changing state while the palette
/// is open shows.
struct SessionRowView: View {
    let row: CommandPalette.SessionRow
    /// The row's tab group, if any: the icon takes its colour.
    let groupColor: Color?
    let isFocused: Bool

    var body: some View {
        PaletteLine(title: row.tabLabel, detail: row.remoteHost ?? row.dirLabel) {
            PaletteSymbol(name: row.remoteHost != nil ? "globe" : "macwindow")
                .foregroundStyle(groupColor.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.secondary))
        } trailing: {
            HStack(spacing: 12) {
                if let pane = row.pane { LiveAgentState(pane: pane) }
                Text(row.isCurrent ? "This pane" : row.place)
            }
        }
        .paletteRow(isFocused: isFocused)
    }

    private struct LiveAgentState: View {
        @ObservedObject var pane: Pane
        var body: some View { PaletteAgentState(phase: pane.agent.phase) }
    }
}

extension CommandPalette.SessionRow {
    /// Where the pane is, leaving out what goes without saying.
    var place: String {
        [session ?? (windowIndex > 1 ? "Window \(windowIndex)" : nil),
         "Tab \(tabIndex)",
         paneCount > 1 ? "Pane \(paneIndex) of \(paneCount)" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }
}

// MARK: - Agent row (agents mode)

/// One running agent. Observes its Pane directly so a phase change
/// while the palette is open (working → needs you) re-renders the
/// row without reopening.
struct PaletteAgentRow: View {
    @ObservedObject var pane: Pane
    let row: CommandPalette.SessionRow
    let isFocused: Bool

    var body: some View {
        PaletteLine(title: pane.agent.label,
                    detail: "\(row.tabLabel) · \(row.remoteHost ?? row.dirLabel)") {
            AgentMark(tool: pane.agent.tool, size: 16)
        } trailing: {
            HStack(spacing: 12) {
                PaletteAgentState(phase: pane.agent.phase)
                Text(row.place)
            }
        }
        .paletteRow(isFocused: isFocused)
    }
}
