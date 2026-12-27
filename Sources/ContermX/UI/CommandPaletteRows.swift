import SwiftUI

/// Heading of a section in a palette list.
struct PaletteSectionCaption: View {
    var text: String

    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, PaletteMetrics.rowInset)
            .padding(.top, 12)
            .padding(.bottom, 6)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The lists there are to search in, in one row over what is offered first. Held
/// down, ⌘ shows the number of each.
struct PaletteLists: View {
    @EnvironmentObject private var state: AppState
    @ObservedObject private var command = CommandKey.shared

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(AppState.paletteCategories.enumerated()), id: \.offset) { i, list in
                PaletteList(title: list.title, symbol: list.symbol, number: command.isHeld ? i + 1 : nil) { state.pickPaletteCategory(i) }
            }
        }
        .padding(.horizontal, PaletteMetrics.panelPadding)
        .padding(.top, PaletteMetrics.panelPadding)
    }

    private struct PaletteList: View {
        let title: String, symbol: String, number: Int?
        let run: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: run) {
                VStack(spacing: 5) {
                    Image(systemName: symbol).font(.system(size: 17)).frame(height: 20)
                    Text(number.map { "⌘\($0)" } ?? title).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.85)
                }
                .foregroundStyle(hovering ? .primary : .secondary)
                .frame(maxWidth: .infinity).frame(height: 58)
                .glassFill(false, hovering: hovering, in: RoundedRectangle(cornerRadius: PaletteMetrics.rowRadius, style: .continuous))
                .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .onHover { hovering = $0 }
            .accessibilityLabel(title)
        }
    }
}

/// Spotlight's proportions on macOS 27, in its own points. Only the width is
/// more generous, for commands and paths.
enum PaletteMetrics {
    static let width: CGFloat = 560
    static let fieldHeight: CGFloat = 84
    static let fieldTextSize: CGFloat = 22
    static let fieldInset: CGFloat = 38
    /// As far from the field's end as from its top and bottom.
    static let tokenInset: CGFloat = (fieldHeight - 38) / 2
    /// Between the field and its results.
    static let gap: CGFloat = 11
    static let corner: CGFloat = 36
    static let panelPadding: CGFloat = 12
    static let rowInset: CGFloat = 18
    static let rowHeight: CGFloat = 48
    /// With a detail under the title.
    static let tallRowHeight: CGFloat = 62
    /// Concentric with the panel.
    static let rowRadius: CGFloat = corner - panelPadding
    static let iconColumn: CGFloat = 32
    static let iconGap: CGFloat = 18
    static let iconSize: CGFloat = 20
    static let titleSize: CGFloat = 17
    static let detailSize: CGFloat = 14
    /// Ends partway through a row, so a longer list looks cut off.
    static let listMaxHeight: CGFloat = 436
}

struct PaletteListHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

extension View {
    /// A row's height, insets and mark.
    func paletteRow(isFocused: Bool) -> some View {
        padding(.horizontal, PaletteMetrics.rowInset)
            .frame(minHeight: PaletteMetrics.rowHeight)
            .glassFill(isFocused, in: RoundedRectangle(cornerRadius: PaletteMetrics.rowRadius,
                                                       style: .continuous))
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isFocused ? [.isButton, .isSelected] : .isButton)
    }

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
                    .font(.system(size: code ? 14.5 : PaletteMetrics.titleSize,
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
                .font(.system(size: 15))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
                .fixedSize()
        }
        .foregroundStyle(.primary)
        .frame(minHeight: detail == nil ? PaletteMetrics.rowHeight : PaletteMetrics.tallRowHeight)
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
    var body: some View {
        Image(systemName: name)
            .font(.system(size: PaletteMetrics.iconSize))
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
/// the word assembles like rolling clock digits instead of typing out.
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
        HStack(spacing: 0) {
            ForEach(Array(text.enumerated()), id: \.offset) { i, ch in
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

    var body: some View {
        if let asset = command.assetName,
           let templated = Self.bundledTemplateImage(named: asset) {
            Image(nsImage: templated)
                .resizable()
                .interpolation(.high)
                .frame(width: 22, height: 22)
        } else if command.icon == RobotGlyph.iconName {
            RobotGlyph(color: .primary, size: 22)
        } else if command.icon == TerraformMark.iconName {
            TerraformGlyph(color: .primary, size: 20)
        } else {
            // Always-safe fallback: the SF Symbol. We reach here when
            // the asset can't be loaded — which must NEVER crash.
            PaletteSymbol(name: command.icon)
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
            PaletteSymbol(name: row.remoteHost != nil ? "network" : "macwindow")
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
