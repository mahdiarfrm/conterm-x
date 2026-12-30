import CoreImage
import CxCore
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
    /// The cards of tabs this window doesn't have.
    fileprivate var far: [UUID: FarTab] = [:]
    /// Where the panes are in the window.
    var paneArea = CGRect.zero
    private var run = 0

    /// The machine to show alone.
    @Published var only: Place = .all
    enum Place: Hashable { case all, machine(String?) }

    var isOpen: Bool { stage != .closed }
    private var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    func open(_ state: AppState) {
        if let home = state.home { home.comeForward(); return home.tabOverview.open(home) }
        guard stage == .closed, let id = state.selectedID else { return }
        state.makeWay(for: .overview)
        run += 1
        front = id
        focus = id
        only = .all
        Elsewhere.shared.look(for: state, shown: true)
        photograph(state, first: id)
        stage = .zoomed
        Sounds.play(.open)
        NSApp.keyWindow?.makeFirstResponder(nil)
    }

    func pickFar(_ state: AppState) {
        far.values.max { $0.panes.count < $1.panes.count }.map { pick($0.id, state) }
    }

    fileprivate func show(_ rows: [[UUID]], _ far: [UUID: FarTab]) {
        // The next one takes the place of one that has ended.
        if let focus, let near = rows.flatMap(\.self).nearest(to: focus, from: self.rows.flatMap(\.self)), near != focus { self.focus = near }
        self.rows = rows
        self.far = far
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
        guard state.tabs.contains(where: { $0.id == id }) else {
            guard let tab = far[id] else { return }
            // One that a window shows comes forward there, and nothing changes here.
            if let app = NSApp.delegate as? AppDelegate, app.shows(tab.session) {
                leave(to: state.selectedID ?? id, state)
                return app.openTab(tab)
            }
            // The window goes over to it, and the overview with what it showed.
            run += 1
            let mine = run
            front = id
            focus = id
            withAnimation(still ? .easeOut(duration: 0.15) : .spring(response: 0.36, dampingFraction: 0.92)) { stage = .zoomed }
            // Another machine takes longer to answer than the way there.
            DispatchQueue.main.asyncAfter(deadline: .now() + (tab.session.host != nil ? 0 : still ? 0.16 : 0.34)) {
                guard self.run == mine else { return }
                (NSApp.delegate as? AppDelegate)?.openTab(tab, instead: state)
            }
            // Still here: its machine didn't answer.
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                if self.run == mine { self.stay(state) }
            }
            return
        }
        // One that is out is shown where it is, and nothing changes here.
        if let tab = state.tabs.first(where: { $0.id == id }), state.isAway(tab) {
            leave(to: state.selectedID ?? id, state)
            return state.reveal(tab)
        }
        leave(to: id, state)
    }

    private func leave(to id: UUID, _ state: AppState) {
        run += 1
        let mine = run
        front = id
        focus = id
        if state.selectedID != id { state.select(id) }
        Sounds.play(.close)
        withAnimation(still ? .easeOut(duration: 0.15) : .spring(response: 0.36, dampingFraction: 0.92)) { stage = .zoomed }
        DispatchQueue.main.asyncAfter(deadline: .now() + (still ? 0.16 : 0.38)) {
            guard self.run == mine else { return }
            self.stage = .closed
            self.pictures = [:]
            // Not from under something that opened over it.
            if !state.paletteOpen { state.focusActiveSurface() }
        }
    }

    /// Back to the grid from a tab elsewhere that hasn't come.
    private func stay(_ state: AppState) {
        guard stage == .zoomed else { return }
        run += 1
        state.trip += 1
        withAnimation(Theme.Spring.snappy) { stage = .grid }
    }

    func dismiss(_ state: AppState) {
        if stage == .zoomed, let front, far[front] != nil { return stay(state) }
        if stage == .grid, let id = state.selectedID { leave(to: id, state) }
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
        case (15, true): if let s = session(state) { state.naming.begin(s) }
        case (51, true): if let s = session(state) { end(s, state) }
        case (13, true):
            guard let tab = state.tabs.first(where: { $0.id == focus }) else { return true }
            close(tab, state)
        // Nothing typed here is for the terminal behind.
        default: return !command
        }
        return true
    }

    /// The one that the chosen tab is in.
    private func session(_ state: AppState) -> Cx.SessionInfo? {
        focus.flatMap { far[$0]?.session } ?? DetachedSessions.shared.session(of: state)
    }

    func end(_ s: Cx.SessionInfo, _ state: AppState) {
        if s.id == state.sessionID.uuidString { state.askToEndSession() } else { DetachedSessions.confirmEnd(s) }
    }

    func close(_ tab: Tab, _ state: AppState) {
        if focus == tab.id { focus = Self.next(from: tab.id, .right, in: rows) ?? Self.next(from: tab.id, .left, in: rows) }
        state.leave(tab: tab)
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
                if let editor = pane.content as? EditorHost {
                    let scale = editor.view.window?.backingScaleFactor ?? 2
                    pictures[pane.id] = editor.view.picture(scale: tab.id == first ? scale : scale / 2)
                    continue
                }
                if tab.id == first {
                    if let surface = TerminalPicture.surface(of: pane.controller?.view?.layer) {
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
                        if let surface = TerminalPicture.surface(of: pane.controller?.view?.layer) {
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
            state?.away.values.forEach { $0.state?.syncSurfaceOcclusion() }
        }
    }

    /// Nothing drawn: every pixel looked at is clear.
    nonisolated static func isBlank(_ surface: IOSurfaceRef) -> Bool {
        guard IOSurfaceLock(surface, .readOnly, nil) == 0 else { return true }
        defer { IOSurfaceUnlock(surface, .readOnly, nil) }
        let base = IOSurfaceGetBaseAddress(surface), row = IOSurfaceGetBytesPerRow(surface)
        let width = IOSurfaceGetWidth(surface), height = IOSurfaceGetHeight(surface)
        // One colour all over: a terminal that has only just woken draws its
        // background before its text.
        let first = base.assumingMemoryBound(to: UInt32.self)[0]
        for y in stride(from: 0, to: height, by: 4) {
            let line = base.advanced(by: y * row).assumingMemoryBound(to: UInt32.self)
            for x in stride(from: 0, to: width, by: 4) where line[x] != first { return false }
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
    @EnvironmentObject private var state: AppState
    @ObservedObject var model: TabOverviewModel
    var body: some View { if model.isOpen { TabOverview(model: model, naming: state.naming, stage: model.stage, focus: model.focus) } }
}

/// How many cards go side by side, and how large.
struct TabOverviewLayout: Equatable {
    let columns: Int
    let card: CGSize
    /// The sections, those that fit beside each other in one line.
    let lines: [[Int]]
    static let gap: CGFloat = 24
    static let margin: CGFloat = 40
    static let caption: CGFloat = 34

    /// Few tabs get large cards, many smaller ones, down to where a terminal
    /// still looks like itself. `aspect` is a card's height for its width,
    /// `starts` are the sections that have to begin a line.
    init(sections: [Int], starts: Set<Int> = [], width: CGFloat, height: CGFloat, aspect: CGFloat) {
        // Side by side, sections of one or two leave room for the next.
        let most = max(sections.count > 1 ? max(sections.reduce(0, +), 3) : sections.first ?? 1, 1)
        var best = (1, CGFloat(0))
        for n in 1...max(1, min(6, most)) {
            let w = min((width - 2 * Self.margin - CGFloat(n - 1) * Self.gap) / CGFloat(n), 420)
            guard w >= 180 || n == 1 else { break }
            let lines = Self.lines(sections, starts, columns: n)
            let rows = lines.reduce(0) { $0 + ($1.map { (sections[$0] + n - 1) / n }.max() ?? 0) }
            let tall = CGFloat(rows) * (w * aspect + Self.caption + Self.gap) + CGFloat(lines.count) * 34
            // The first that shows everything is the largest that does.
            best = (n, max(w, 120))
            if tall <= height { break }
        }
        columns = best.0
        card = CGSize(width: best.1, height: best.1 * aspect)
        lines = Self.lines(sections, starts, columns: best.0)
    }

    static func lines(_ sections: [Int], _ starts: Set<Int>, columns: Int) -> [[Int]] {
        var out: [[Int]] = [], free = 0
        for (i, n) in sections.enumerated() {
            if out.isEmpty || n > free || starts.contains(i) { out.append([]); free = columns }
            out[out.count - 1].append(i)
            free -= n
        }
        return out
    }

    /// How wide so many cards are together, in as many rows as they need.
    func width(of cards: Int) -> CGFloat {
        let n = CGFloat(max(1, min(cards, columns)))
        return n * card.width + (n - 1) * Self.gap
    }

    func rows<T>(_ items: [T]) -> [[T]] {
        stride(from: 0, to: items.count, by: columns).map { Array(items[$0..<min($0 + columns, items.count)]) }
    }
}

struct TabOverview: View {
    @EnvironmentObject var state: AppState
    @EnvironmentObject var tabGroups: TabGroupStore
    let model: TabOverviewModel
    let naming: SessionNaming
    let stage: TabOverviewModel.Stage
    let focus: UUID?
    static let space = "overview"
    private static let top: CGFloat = 56

    @ObservedObject private var detached = DetachedSessions.shared
    @ObservedObject private var elsewhere = Elsewhere.shared
    /// The session that gets another name, for which its heading is needed.
    @State private var renamed: String?

    private enum Card: Identifiable {
        case tab(Tab), far(FarTab)
        var id: UUID { switch self { case .tab(let t): t.id; case .far(let f): f.id } }
    }

    private struct Section: Identifiable {
        let id: String
        /// Above the first of each machine.
        var machine: DetachedSessions.Machine?
        /// Whose tabs they are, above the first of them. None while it is the
        /// only one there is and keeps its name.
        var session: Cx.SessionInfo?
        var group: TabGroup?
        var cards: [Card]
        /// Whether nothing may stand before it in its line.
        var startsLine = false
        var hasHeading: Bool { session != nil || group != nil }
    }

    /// The window's own tabs, loose and by group.
    private var own: [Section] {
        var parts = ([(nil, state.tabs.filter { tabGroups.group(id: $0.groupID) == nil })]
            + tabGroups.groups.map { g in (g, state.tabs.filter { $0.groupID == g.id }) })
            .filter { !$0.1.isEmpty }
            .map { (g: TabGroup?, tabs) in Section(id: "own" + (g?.id.uuidString ?? ""), group: g, cards: tabs.map(Card.tab)) }
        if hasOthers || renamed == state.sessionID.uuidString, !parts.isEmpty { parts[0].session = detached.session(of: state) ?? unheard }
        return parts
    }
    /// The window's session, before its server has told of it.
    private var unheard: Cx.SessionInfo {
        .init(id: state.sessionID.uuidString, label: state.sessionLabel, title: "This Window", cwd: nil, tabs: state.tabs.count, panes: [], open: true)
    }

    private var others: [Cx.SessionInfo] {
        detached.machines.filter { $0.error == nil }.flatMap(\.sessions).filter { $0.isRunning && $0.id != state.sessionID.uuidString }
    }
    private var hasOthers: Bool { !others.isEmpty || detached.machines.count > 1 }

    /// Everything within reach, the window's machine first.
    private var sections: [Section] {
        guard hasOthers else { return own }
        let here = detached.machines.filter { $0.host == state.host }, rest = detached.machines.filter { $0.host != state.host }
        let list = here.isEmpty ? [.init(host: state.host, error: nil, sessions: [])] + rest : here + rest
        return list.filter { model.only == .all || model.only == .machine($0.host) }.flatMap { m -> [Section] in
            let mine = m.host == state.host ? own : []
            // By number, so that each is found where it was.
            let more = (m.error == nil ? others.filter { $0.host == m.host } : []).enumerated()
                .sorted { ($0.element.number ?? .max, $0.offset) < ($1.element.number ?? .max, $1.offset) }.map(\.element)
            var parts = mine + more.map { s in Section(id: m.id + "/" + s.id, session: s, cards: elsewhere.tabs(of: s).map(Card.far)) }.filter { !$0.cards.isEmpty }
            // What comes after a group of tabs isn't in it.
            if mine.count > 1, parts.count > mine.count { parts[mine.count].startsLine = true }
            if detached.machines.count > 1 {
                if parts.isEmpty { parts.append(Section(id: m.id, cards: [])) }
                parts[0].machine = m
                parts[0].startsLine = true
            }
            return parts
        }
    }

    var body: some View {
        GeometryReader { geo in
            let sections = sections, area = model.paneArea
            let layout = TabOverviewLayout(sections: sections.map(\.cards.count), starts: Set(sections.indices.filter { sections[$0].startsLine }), width: geo.size.width,
                                           height: geo.size.height - Self.top - 24,
                                           aspect: area.width > 0 ? min(max(area.height / area.width, 0.4), 1) : 0.62)
            let lines = layout.lines.map { $0.map { sections[$0] } }
            let rows = lines.flatMap { line in
                let parts = line.map { layout.rows($0.cards.map(\.id)) }
                return (0..<(parts.map(\.count).max() ?? 0)).map { r in parts.flatMap { $0.indices.contains(r) ? $0[r] : [] } }
            }
            ZStack(alignment: .top) {
                Rectangle().fill(.regularMaterial)
                    .overlay(Color.black.opacity(0.18))
                    .opacity(stage == .grid ? 1 : 0)
                    .contentShape(Rectangle())
                    .onTapGesture { model.dismiss(state) }
                ScrollViewReader { scroll in
                    ScrollView {
                        VStack(alignment: .leading, spacing: TabOverviewLayout.gap) {
                            ForEach(Array(lines.enumerated()), id: \.element.first?.id) { i, line in
                                VStack(alignment: .leading, spacing: 12) {
                                    if let m = line.first?.machine { machine(m).padding(.top, i == 0 ? 0 : 14) }
                                    HStack(alignment: .bottom, spacing: TabOverviewLayout.gap) {
                                        ForEach(line) { self.section($0, layout, isAlone: sections.count == 1) }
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
                model.show(rows, far(in: sections))
                model.appeared()
            }
            .onChange(of: rows) { _, ids in model.show(ids, far(in: sections)) }
            .onReceive(naming.$session.map { $0?.id }.removeDuplicates()) { renamed = $0 }
            .onDisappear { naming.end(keeping: false) }
            // A machine that answers late brings sessions of its own.
            .onChange(of: detached.machines) { elsewhere.fetch(shown: true) }
            .task {
                while !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled, NSApp.isActive else { continue }
                    detached.refreshReachable()
                    elsewhere.fetch(shown: true)
                }
            }
        }
        .ignoresSafeArea()
        // ⌘1, ⌘T and their like go to a tab: follow. A tab that closed only
        // hands its place on.
        .onChange(of: state.selectedID) { old, new in
            if let new, new != model.front, state.tabs.contains(where: { $0.id == old }) { model.pick(new, state) }
        }
        .accessibilityAddTraits(.isModal)
    }

    private func far(in sections: [Section]) -> [UUID: FarTab] {
        Dictionary(sections.flatMap(\.cards).compactMap { if case .far(let f) = $0 { (f.id, f) } else { nil } }, uniquingKeysWith: { a, _ in a })
    }

    private func machine(_ m: DetachedSessions.Machine) -> some View {
        HStack(spacing: 10) {
            MachineName(host: m.host).font(.system(size: 18, weight: .bold))
            if m.error != nil {
                Text("Can't be reached").foregroundStyle(.secondary)
                Button("Try Again") { m.host.map(RemoteHosts.shared.refresh) }.buttonStyle(.press).foregroundStyle(.secondary)
            } else {
                GlassButton(symbol: "plus", help: "New Session on \(m.host.map(CxRemote.display) ?? "This Mac")", size: 26) {
                    guard let app = NSApp.delegate as? AppDelegate else { return }
                    if let host = m.host { app.openNewSession(on: host, instead: state) }
                    else { app.openNewWindow(instead: app.controller(of: state)) }
                }
            }
        }
        .contextMenu { MachineIconMenu(host: m.host) }
        .opacity(stage == .grid ? 1 : 0)
        .accessibilityAddTraits(.isHeader)
    }

    private func section(_ s: Section, _ layout: TabOverviewLayout, isAlone: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if s.hasHeading, !isAlone || renamed != nil && s.session?.id == renamed {
                SectionHeading(session: s.session, group: s.group, isHere: s.session?.id == state.sessionID.uuidString, model: model, naming: naming)
                    .frame(width: layout.width(of: s.cards.count))
                    .opacity(stage == .grid ? 1 : 0)
            }
            ForEach(layout.rows(s.cards), id: \.first?.id) { row in
                HStack(spacing: TabOverviewLayout.gap) {
                    ForEach(row) { card in
                        Group {
                            switch card {
                            case .tab(let t): TabCard(tab: t, tree: t.paneTree, model: model, stage: stage, focused: focus == t.id, size: layout.card)
                            case .far(let f): FarCard(tab: f, model: model, stage: stage, focused: focus == f.id, size: layout.card)
                            }
                        }
                        .id(card.id)
                    }
                }
            }
        }
    }

    private var controls: some View {
        HStack(spacing: Glass.gap) {
            Spacer()
            if detached.machines.count > 1 { PlacePicker(model: model).glassBubble() }
            GlassButton(symbol: "plus", help: "New Tab (⌘T)") { state.newTab() }.glassBubble()
            GlassButton(symbol: "macwindow", help: "Go to Session (⇧⌘O)") {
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

/// Which session the tabs below are in, as far as its line goes, and what can be
/// done to it.
private struct SectionHeading: View {
    let session: Cx.SessionInfo?
    let group: TabGroup?
    let isHere: Bool
    let model: TabOverviewModel
    @ObservedObject var naming: SessionNaming
    @EnvironmentObject private var state: AppState
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            if let session {
                SessionTitle(session: session, naming: naming)
                    .layoutPriority(1)
                    .onTapGesture(count: 2) { naming.begin(session) }
                if isHere { HereMark() } else if let place = DetachedSessions.whereabouts(session) {
                    Text(place).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            if let group {
                Circle().fill(TabGroup.color(forKey: group.colorKey)).frame(width: 8, height: 8)
                Text(group.name).font(.system(size: 13, weight: .semibold)).lineLimit(1)
            }
            Rectangle().fill(Color.primary.opacity(0.16)).frame(height: 1).frame(minWidth: 0)
            if let session, hovering, !naming.isOn {
                HStack(spacing: 0) {
                    if SessionNaming.canName(session) { GlassButton(symbol: "pencil", help: "Rename (⌘R)", size: 26) { naming.begin(session) } }
                    GlassButton(symbol: "power", help: "End Session… (⌘⌫)", size: 26) { model.end(session, state) }
                }
                .transition(.opacity)
            }
        }
        .frame(height: 24)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(Theme.Spring.snappy, value: hovering)
        .contextMenu {
            if isHere { SessionMenuItems() }
            else if let session {
                Button("Open in New Window") { (NSApp.delegate as? AppDelegate)?.openSession(session) }
                if SessionNaming.canName(session) { Button("Rename…") { naming.begin(session) } }
                Divider()
                Button("End Session…", role: .destructive) { model.end(session, state) }
            }
        }
        .accessibilityElement(children: naming.isOn ? .contain : .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityActions {
            if let session {
                Button("Rename…") { naming.begin(session) }
                Button("End Session…") { model.end(session, state) }
            }
        }
    }
}

/// All machines, or one of them.
private struct PlacePicker: View {
    @ObservedObject var model: TabOverviewModel
    @ObservedObject private var detached = DetachedSessions.shared

    var body: some View {
        Menu {
            Picker("Machine", selection: $model.only.animation(Theme.Spring.snappy)) {
                Text("All Machines").tag(TabOverviewModel.Place.all)
                ForEach(detached.machines) { MachineName(host: $0.host).tag(TabOverviewModel.Place.machine($0.host)) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: Theme.ui(6)) {
                if case .machine(let host) = model.only { MachineName(host: host) } else { Text("All Machines") }
                Image(systemName: "chevron.up.chevron.down").font(.system(size: Theme.ui(9), weight: .semibold)).foregroundStyle(.secondary)
            }
            .font(.system(size: Theme.ui(12.5), weight: .medium))
            .padding(.horizontal, Theme.ui(14))
            .frame(height: Glass.bar)
            .contentShape(Capsule())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Show One Machine")
    }
}

/// A tab of another session: what its screen says, over its name.
private struct FarCard: View {
    let tab: FarTab
    @ObservedObject var model: TabOverviewModel
    let stage: TabOverviewModel.Stage
    let focused: Bool
    let size: CGSize
    @EnvironmentObject var state: AppState
    @ObservedObject private var elsewhere = Elsewhere.shared
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var hovering = false

    private var inGrid: Bool { stage == .grid }
    private var zooms: Bool { model.front == tab.id && !still }
    private var detail: String? { tab.panes.count > 1 ? "\(tab.panes.count) panes" : nil }
    /// The only tab of a session that nobody named has its name above it already.
    private var name: String {
        tab.name != tab.session.name ? tab.name : SessionNews(tab.session, tab.panes.compactMap { DetachedSessions.shared.pane($0, on: tab.session.host) }).line
    }

    var body: some View {
        VStack(spacing: 0) {
            let shape = RoundedRectangle(cornerRadius: 14, style: .continuous), full = model.paneArea, zoomed = zooms && !inGrid
            FarScreens(tab: tab, texts: elsewhere.texts, theme: elsewhere.theme)
                .frame(width: size.width, height: size.height)
                .clipShape(shape)
                .overlay { shape.strokeBorder(Color.primary.opacity(focused ? 0.85 : 0.14), lineWidth: focused ? 2 : 0.5).opacity(inGrid ? 1 : 0) }
                .shadow(color: .black.opacity(inGrid ? 0.3 : 0), radius: 12, y: 6)
                .visualEffect { content, geo in
                    let at = geo.frame(in: .named(TabOverview.space))
                    return content
                        .scaleEffect(zoomed && at.width > 0 ? full.width / at.width : 1)
                        .offset(x: zoomed ? full.midX - at.midX : 0, y: zoomed ? full.midY - at.midY : 0)
                }
                .scaleEffect(hovering && inGrid && !still ? 1.025 : 1)
                .animation(Theme.Spring.snappy, value: hovering)
                .accessibilityHidden(true)
            HStack(spacing: 6) {
                if let agent = tab.pane?.agent { AgentMark(tool: AgentTool(rawValue: agent.tool) ?? .generic, size: 14) }
                Text(name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                if let detail { Text(detail).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1) }
                switch tab.pane?.agent?.phase {
                case .attention: Circle().fill(Glass.attention).frame(width: 7, height: 7)
                case .working: DotSphere(size: 16)
                default: EmptyView()
                }
            }
            .padding(.horizontal, 6)
            .frame(height: TabOverviewLayout.caption)
            .opacity(inGrid ? 1 : 0)
        }
        .frame(width: size.width)
        .scaleEffect(inGrid || zooms || still ? 1 : 0.9)
        .opacity(inGrid || zooms ? 1 : 0)
        .zIndex(zooms ? 1 : 0)
        .contentShape(Rectangle())
        .onHover { hovering = $0; if $0 { model.focus = tab.id } }
        .onTapGesture { model.pick(tab.id, state) }
        .contextMenu {
            Button("Open Here") { model.pick(tab.id, state) }
            Button("Open in New Window") { (NSApp.delegate as? AppDelegate)?.openTab(tab) }
            Divider()
            Button("End Session…", role: .destructive) { DetachedSessions.confirmEnd(tab.session) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(tab.spoken)
        .accessibilityAddTraits(focused ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.pick(tab.id, state) }
        .accessibilityAction(named: "Open in New Window") { (NSApp.delegate as? AppDelegate)?.openTab(tab) }
        .accessibilityAction(named: "End Session…") { DetachedSessions.confirmEnd(tab.session) }
        .transition(.scale(scale: 0.8).combined(with: .opacity))
    }
}

/// A tab as it looks, over its name.
private struct TabCard: View {
    @ObservedObject private var cutOff = CutOffPanes.shared
    @ObservedObject var tab: Tab
    @ObservedObject var tree: PaneTree
    @ObservedObject var model: TabOverviewModel
    @ObservedObject private var elsewhere = Elsewhere.shared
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
        .modifier(TabActions(tab: tab, selected: state.selectedID == tab.id) { model.pick(tab.id, state) })
        .transition(.scale(scale: 0.8).combined(with: .opacity))
    }

    private var picture: some View {
        let full = model.paneArea, zoomed = zooms && !inGrid
        let shape = RoundedRectangle(cornerRadius: Self.corner, style: .continuous)
        return ZStack(alignment: .topLeading) {
            ForEach(PaneMap.shown(tree, in: CGRect(origin: .zero, size: size), gap: 3), id: \.pane.id) { tile in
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
        } else if let text = elsewhere.texts[pane.id.uuidString] {
            // A tab nobody has looked at yet has drawn nothing here.
            GeometryReader { geo in
                FarScreen(id: pane.id.uuidString, text: text, pane: DetachedSessions.shared.pane(pane.id.uuidString, on: state.host), size: geo.size, theme: elsewhere.theme)
            }
        } else {
            Rectangle().fill(.background.opacity(0.6))
        }
    }

    private var caption: some View {
        HStack(spacing: 6) {
            TabMark(tab: tab)
            if state.isAway(tab) { AwayMark() }
            PaneNamed(tab: tab, tree: tree)
                .font(.system(size: 12.5, weight: state.selectedID == tab.id ? .semibold : .medium))
            if cutOff.contains(tab) { LinkMark(size: 16) } else if tab.agentPhase == .working { DotSphere(size: 16) }
        }
        .padding(.horizontal, 6)
    }
}

/// The panes of a tab elsewhere, arranged and coloured as they are there.
struct FarScreens: View {
    let tab: FarTab
    let texts: [String: String]
    let theme: ThemeCatalog.Theme?
    /// In place of the theme's ground, and of a font as wide as fits.
    var ground: Color?
    var font: (family: String?, size: Double)?
    var gap: CGFloat = 3
    var inset: CGFloat = 5
    /// Left free above the text, as a terminal does for its pill.
    var top: CGFloat = 0
    /// Of the text alone.
    var blur: CGFloat = 0

    var body: some View {
        GeometryReader { geo in
            let all = CGRect(origin: .zero, size: geo.size)
            let tiles = tab.tree.map { FarTab.tiles($0, in: all, gap: gap) } ?? tab.panes.first.map { [($0, all)] } ?? []
            ForEach(tiles, id: \.0) { id, rect in
                let pane = DetachedSessions.shared.pane(id, on: tab.session.host)
                FarScreen(id: id, text: texts[id] ?? "", pane: pane, size: rect.size, theme: theme, inset: inset, top: top, ground: ground, font: font, blur: blur)
                    .offset(x: rect.minX, y: rect.minY)
            }
        }
        .background(Color.primary.opacity(0.12))
    }
}

/// One of them, as wide as its terminal is.
private struct FarScreen: View {
    let id: String, text: String
    let pane: Cx.PaneInfo?
    let size: CGSize
    let theme: ThemeCatalog.Theme?
    var inset: CGFloat = 5, top: CGFloat = 0
    var ground: Color?
    var font: (family: String?, size: Double)?
    var blur: CGFloat = 0
    @Environment(\.colorScheme) private var scheme
    @Environment(\.displayScale) private var scale

    var body: some View {
        Drawn(key: .init(pane: id, text: text, cols: Int(pane?.size.cols ?? 80), isList: pane?.type != nil, width: size.width, height: size.height,
                         inset: inset, top: top, font: font.map { CGFloat($0.size) }, family: font?.family, theme: theme, isDark: scheme == .dark, scale: scale),
              ground: ground ?? theme?.background ?? Color(nsColor: .textBackgroundColor), blur: blur)
    }
}

/// The picture of its text, once there is one.
private struct Drawn: View {
    let key: ScreenPictures.Key
    let ground: Color, blur: CGFloat
    /// The last there was: of the text before, or at the size before.
    @State private var last: CGImage?

    var body: some View {
        let pictures = ScreenPictures.shared
        ground
            .overlay(alignment: .topLeading) {
                if let image = pictures.picture(key) ?? last ?? pictures.standIn(key) {
                    Image(decorative: image, scale: 1).resizable()
                        .frame(width: key.width, height: key.width * CGFloat(image.height) / CGFloat(max(image.width, 1)))
                        .blur(radius: blur)
                }
            }
            .frame(width: key.width, height: key.height, alignment: .topLeading)
            .clipped()
            .task(id: key) {
                // While its size changes, only the one it comes to rest at.
                if last != nil, pictures.picture(key) == nil { try? await Task.sleep(for: .milliseconds(50)) }
                guard !Task.isCancelled, let image = await pictures.draw(key), !Task.isCancelled else { return }
                last = image
            }
    }
}
