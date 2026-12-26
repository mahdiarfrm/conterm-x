import CoreImage
import SwiftUI

/// Every tab of the window as a picture of itself, group by group. The tab in
/// front shrinks into its place among them, and the one picked grows out of
/// its own.
@MainActor final class TabOverviewModel: ObservableObject {
    enum Stage { case closed, zoomed, grid }
    enum Move { case left, right, up, down }

    @Published private(set) var stage = Stage.closed
    /// Where the keyboard is.
    @Published var focus: UUID?
    /// The tab that fills the window while `zoomed`.
    @Published private(set) var front: UUID?
    @Published fileprivate(set) var pictures: [UUID: CGImage] = [:]
    /// The cards as they stand, for the arrow keys.
    fileprivate(set) var rows: [[UUID]] = []
    /// Where the panes are in the window.
    var paneArea = CGRect.zero
    private var run = 0

    var isOpen: Bool { stage != .closed }
    private var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    func open(_ state: AppState) {
        guard stage == .closed, let id = state.selectedID else { return }
        run += 1
        front = id
        focus = id
        photograph(state, first: id)
        stage = .zoomed
        Sounds.play(.zoom)
        NSApp.keyWindow?.makeFirstResponder(nil)
    }

    /// Shrinks the front tab into the grid, once the cards are there and
    /// watching: a change before that would reach only some of them.
    fileprivate func appeared() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.03) {
            guard self.stage == .zoomed else { return }
            withAnimation(self.still ? .easeOut(duration: 0.15) : .spring(response: 0.42, dampingFraction: 0.86)) { self.stage = .grid }
        }
    }

    /// Brings the tab to the front and leaves.
    func pick(_ id: UUID, _ state: AppState) {
        guard stage == .grid else { return }
        run += 1
        let mine = run
        front = id
        focus = id
        if state.selectedID != id { state.select(id) }
        Sounds.play(.zoom)
        withAnimation(still ? .easeOut(duration: 0.15) : .spring(response: 0.36, dampingFraction: 0.92)) { stage = .zoomed }
        DispatchQueue.main.asyncAfter(deadline: .now() + (still ? 0.16 : 0.38)) {
            guard self.run == mine else { return }
            self.stage = .closed
            self.pictures = [:]
            // Not from under something that opened over it.
            if !state.paletteOpen { state.focusActiveSurface() }
        }
    }

    func dismiss(_ state: AppState) {
        if let id = state.selectedID { pick(id, state) }
    }

    /// True when the key was for the overview.
    func key(_ event: NSEvent, _ state: AppState) -> Bool {
        let command = event.modifierFlags.contains(.command)
        switch (event.keyCode, command) {
        case (53, _): dismiss(state)
        case (36, false), (76, false), (49, false): if let focus { pick(focus, state) }
        case (123, false): move(.left)
        case (124, false): move(.right)
        case (125, false): move(.down)
        case (126, false): move(.up)
        case (13, true):
            guard let tab = state.tabs.first(where: { $0.id == focus }) else { return true }
            close(tab, state)
        // Nothing typed here is for the terminal behind.
        default: return !command
        }
        return true
    }

    func close(_ tab: Tab, _ state: AppState) {
        if focus == tab.id { focus = Self.next(from: tab.id, .right, in: rows) ?? Self.next(from: tab.id, .left, in: rows) }
        withAnimation(Theme.Spring.snappy) { state.closeTab(tab) }
    }

    private func move(_ way: Move) {
        guard let focus, let next = Self.next(from: focus, way, in: rows) else { return }
        withAnimation(.easeOut(duration: 0.12)) { self.focus = next }
        Sounds.play(.move)
    }

    /// Left and right run on into the next row; up and down keep the column.
    static func next(from id: UUID, _ way: Move, in rows: [[UUID]]) -> UUID? {
        guard let r = rows.firstIndex(where: { $0.contains(id) }), let c = rows[r].firstIndex(of: id) else { return rows.first?.first }
        let all = rows.flatMap { $0 }, i = all.firstIndex(of: id)!
        switch way {
        case .left: return i > 0 ? all[i - 1] : nil
        case .right: return i + 1 < all.count ? all[i + 1] : nil
        case .up: return r > 0 ? rows[r - 1][min(c, rows[r - 1].count - 1)] : nil
        case .down: return r + 1 < rows.count ? rows[r + 1][min(c, rows[r + 1].count - 1)] : nil
        }
    }

    // MARK: Pictures

    private nonisolated static let painter = CIContext(options: [.cacheIntermediates: false])

    /// The last frame each pane drew. The tab in front at once and in full,
    /// as it is first seen at its own size; the rest as they come.
    private func photograph(_ state: AppState, first: UUID) {
        let mine = run
        var waiting: [Task<Void, Never>] = []
        for tab in state.tabs {
            for pane in tab.paneTree.root.leaves() {
                if tab.id == first {
                    if let surface = LiquidDropView.surface(of: pane.controller?.view?.layer) {
                        pictures[pane.id] = Self.picture(surface, scale: 1)
                    }
                    continue
                }
                // A hidden terminal is paused, and its frame is wiped after
                // some seconds: wake it, and wait for one with something in it.
                pane.controller?.setVisible(true)
                waiting.append(Task { [weak self] in
                    for _ in 0..<12 {
                        guard let self, self.run == mine else { return }
                        if let surface = LiquidDropView.surface(of: pane.controller?.view?.layer) {
                            nonisolated(unsafe) let surface = surface
                            let image = await Task.detached(priority: .userInitiated) {
                                Self.isBlank(surface) ? nil : Self.picture(surface, scale: 0.5)
                            }.value
                            if let image {
                                if self.run == mine { self.pictures[pane.id] = image }
                                return
                            }
                        }
                        try? await Task.sleep(for: .milliseconds(30))
                    }
                })
            }
        }
        guard !waiting.isEmpty else { return }
        Task { [weak state] in
            for task in waiting { await task.value }
            state?.syncSurfaceOcclusion()
        }
    }

    /// Nothing drawn: every pixel looked at is clear.
    nonisolated static func isBlank(_ surface: IOSurfaceRef) -> Bool {
        guard IOSurfaceLock(surface, .readOnly, nil) == 0 else { return true }
        defer { IOSurfaceUnlock(surface, .readOnly, nil) }
        let base = IOSurfaceGetBaseAddress(surface), row = IOSurfaceGetBytesPerRow(surface)
        let width = IOSurfaceGetWidth(surface), height = IOSurfaceGetHeight(surface)
        for y in stride(from: 0, to: height, by: 4) {
            let line = base.advanced(by: y * row).assumingMemoryBound(to: UInt32.self)
            for x in stride(from: 0, to: width, by: 4) where line[x] != 0 { return false }
        }
        return true
    }

    private nonisolated static func picture(_ surface: IOSurfaceRef, scale: CGFloat) -> CGImage? {
        let image = CIImage(ioSurface: surface).transformed(by: .init(scaleX: scale, y: scale))
        return painter.createCGImage(image, from: image.extent.integral)
    }
}

/// Mounts the overview while it is open.
struct TabOverviewHost: View {
    @ObservedObject var model: TabOverviewModel
    var body: some View { if model.isOpen { TabOverview(model: model, stage: model.stage, focus: model.focus) } }
}

/// How many cards go side by side, and how large.
struct TabOverviewLayout: Equatable {
    let columns: Int
    let card: CGSize
    static let gap: CGFloat = 24
    static let margin: CGFloat = 40
    static let caption: CGFloat = 34

    /// Few tabs get large cards, many smaller ones, down to where a terminal
    /// still looks like itself. `aspect` is a card's height for its width.
    init(sections: [Int], width: CGFloat, height: CGFloat, aspect: CGFloat) {
        let most = max(sections.max() ?? 1, 1)
        var best = (1, CGFloat(0))
        for n in 1...max(1, min(6, most)) {
            let w = min((width - 2 * Self.margin - CGFloat(n - 1) * Self.gap) / CGFloat(n), 420)
            guard w >= 180 || n == 1 else { break }
            let rows = sections.reduce(0) { $0 + ($1 + n - 1) / n }
            let tall = CGFloat(rows) * (w * aspect + Self.caption + Self.gap) + CGFloat(sections.count) * 30
            // The first that shows everything is the largest that does.
            best = (n, max(w, 120))
            if tall <= height { break }
        }
        columns = best.0
        card = CGSize(width: best.1, height: best.1 * aspect)
    }

    func rows<T>(_ items: [T]) -> [[T]] {
        stride(from: 0, to: items.count, by: columns).map { Array(items[$0..<min($0 + columns, items.count)]) }
    }
}

struct TabOverview: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var tabGroups: TabGroupStore
    let model: TabOverviewModel
    let stage: TabOverviewModel.Stage
    let focus: UUID?
    static let space = "overview"
    private static let top: CGFloat = 56

    /// Loose tabs, then each group.
    private var sections: [(group: TabGroup?, tabs: [Tab])] {
        ([(nil, state.tabs.filter { tabGroups.group(id: $0.groupID) == nil })]
            + tabGroups.groups.map { g in (g, state.tabs.filter { $0.groupID == g.id }) }).filter { !$0.tabs.isEmpty }
    }

    var body: some View {
        GeometryReader { geo in
            let sections = sections, area = model.paneArea
            let layout = TabOverviewLayout(sections: sections.map(\.tabs.count), width: geo.size.width,
                                           height: geo.size.height - Self.top - 24,
                                           aspect: area.width > 0 ? min(max(area.height / area.width, 0.4), 1) : 0.62)
            let rows = sections.map { layout.rows($0.tabs) }
            ZStack(alignment: .top) {
                Rectangle().fill(.regularMaterial)
                    .overlay(Color.black.opacity(0.18))
                    .opacity(stage == .grid ? 1 : 0)
                    .contentShape(Rectangle())
                    .onTapGesture { model.dismiss(state) }
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(alignment: .leading, spacing: TabOverviewLayout.gap) {
                            ForEach(Array(sections.enumerated()), id: \.element.group?.id) { i, section in
                                VStack(alignment: .leading, spacing: 12) {
                                    if sections.count > 1 { heading(section.group, section.tabs.count) }
                                    ForEach(rows[i], id: \.first?.id) { row in
                                        HStack(spacing: TabOverviewLayout.gap) {
                                            ForEach(row) { TabCard(tab: $0, tree: $0.paneTree, model: model, stage: stage, focused: focus == $0.id,
                                                                    size: layout.card).id($0.id) }
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.top, 12)
                        .padding(.bottom, 32)
                        .frame(maxWidth: .infinity, minHeight: geo.size.height - Self.top)
                    }
                    .scrollClipDisabled()
                    .scrollIndicators(.never)
                    .padding(.top, Self.top)
                    .onChange(of: focus) { _, id in
                        if let id { withAnimation(Theme.Spring.snappy) { scroll.scrollTo(id) } }
                    }
                }
                controls
                    .opacity(stage == .grid ? 1 : 0)
            }
            .coordinateSpace(name: Self.space)
            .onAppear {
                model.rows = rows.flatMap { $0.map { $0.map(\.id) } }
                model.appeared()
            }
            .onChange(of: rows.flatMap { $0.map { $0.map(\.id) } }) { _, ids in model.rows = ids }
        }
        .ignoresSafeArea()
        // ⌘1, ⌘T and their like go to a tab: follow. A tab that closed only
        // hands its place on.
        .onChange(of: state.selectedID) { old, new in
            if let new, new != model.front, state.tabs.contains(where: { $0.id == old }) { model.pick(new, state) }
        }
        .accessibilityAddTraits(.isModal)
    }

    private func heading(_ group: TabGroup?, _ count: Int) -> some View {
        HStack(spacing: 7) {
            if let group { Circle().fill(TabGroup.color(forKey: group.colorKey)).frame(width: 8, height: 8) }
            Text(group?.name ?? "Tabs").font(.system(size: 13, weight: .semibold))
            Text("\(count)").font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
        }
        .opacity(stage == .grid ? 1 : 0)
        .accessibilityAddTraits(.isHeader)
    }

    private var controls: some View {
        HStack(spacing: Glass.gap) {
            Spacer()
            GlassButton(symbol: "plus", help: "New Tab (⌘T)") { state.addTab() }.glassBubble()
            GlassButton(symbol: "clock.arrow.circlepath", help: "All Sessions") {
                model.dismiss(state)
                state.openSessions()
            }
            .glassBubble()
            GlassButton(symbol: "checkmark", help: "Done (esc)") { model.dismiss(state) }.glassBubble()
        }
        .padding(.trailing, Glass.gap)
        .padding(.top, GlassTabBar.topInset)
    }
}

/// A tab as it looks, over its name.
private struct TabCard: View {
    @ObservedObject var tab: Tab
    @ObservedObject var tree: PaneTree
    @ObservedObject var model: TabOverviewModel
    let stage: TabOverviewModel.Stage
    let focused: Bool
    let size: CGSize
    @EnvironmentObject var state: AppState
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var hovering = false

    private static let corner: CGFloat = 14
    private var inGrid: Bool { stage == .grid }
    /// The one that fills the window at either end.
    private var zooms: Bool { model.front == tab.id && !still }

    var body: some View {
        VStack(spacing: 0) {
            picture
            caption
                .frame(height: TabOverviewLayout.caption)
                .opacity(inGrid ? 1 : 0)
                // Gone before its picture grows over it.
                .animation(inGrid ? .easeOut(duration: 0.2).delay(0.15) : .linear(duration: 0.05), value: inGrid)
        }
        .frame(width: size.width)
        .scaleEffect(inGrid || zooms || still ? 1 : 0.9)
        .opacity(inGrid || zooms ? 1 : 0)
        .zIndex(zooms ? 1 : 0)
        .contentShape(Rectangle())
        .onHover { hovering = $0; if $0 { model.focus = tab.id } }
        .onTapGesture { model.pick(tab.id, state) }
        .modifier(TabActions(tab: tab, selected: state.selectedID == tab.id))
        .transition(.scale(scale: 0.8).combined(with: .opacity))
    }

    private var picture: some View {
        let full = model.paneArea, zoomed = zooms && !inGrid
        let shape = RoundedRectangle(cornerRadius: Self.corner, style: .continuous)
        return ZStack(alignment: .topLeading) {
            ForEach(PaneMapThumb.shown(tree, in: CGRect(origin: .zero, size: size), gap: 3), id: \.pane.id) { tile in
                pane(tile.pane)
                    .frame(width: tile.rect.width, height: tile.rect.height)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .offset(x: tile.rect.minX, y: tile.rect.minY)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(focused ? Color.primary.opacity(0.85) : Color.primary.opacity(0.14), lineWidth: focused ? 2 : 0.5)
                .opacity(inGrid ? 1 : 0)
        }
        .shadow(color: .black.opacity(inGrid ? 0.3 : 0), radius: 12, y: 6)
        .visualEffect { content, geo in
            let at = geo.frame(in: .named(TabOverview.space))
            return content
                .scaleEffect(zoomed && at.width > 0 ? full.width / at.width : 1)
                .offset(x: zoomed ? full.midX - at.midX : 0, y: zoomed ? full.midY - at.midY : 0)
        }
        .scaleEffect(hovering && inGrid && !still ? 1.025 : 1)
        .overlay(alignment: .topTrailing) {
            if hovering, inGrid {
                GlassButton(symbol: "xmark", help: "Close Tab (⌘W)", size: 28) { model.close(tab, state) }
                    .glassBubble(in: Circle())
                    .padding(8)
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
            }
        }
        .animation(Theme.Spring.snappy, value: hovering)
    }

    @ViewBuilder private func pane(_ pane: Pane) -> some View {
        if let image = model.pictures[pane.id] {
            Image(decorative: image, scale: 1).resizable().interpolation(.high)
        } else {
            Rectangle().fill(.background.opacity(0.6))
        }
    }

    private var caption: some View {
        HStack(spacing: 6) {
            TabMark(tab: tab)
            PaneNamed(tab: tab, tree: tree)
                .font(.system(size: 12.5, weight: state.selectedID == tab.id ? .semibold : .medium))
            if tab.agentPhase == .working { DotSphere(size: 16) }
        }
        .padding(.horizontal, 6)
    }
}
