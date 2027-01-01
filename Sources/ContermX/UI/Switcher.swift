import AppKit
import CxCore
import SwiftUI

/// Every session by its machine, with what goes on in it: from the name of the
/// machine at the left of the tabs. What has the focus is shown large beside
/// the list.
@MainActor
final class SwitcherModel: ObservableObject {
    @Published var isOpen = false
    @Published var query = "" { didSet { if query != oldValue { settle() } } }
    @Published var focus: String?
    /// The row the arrow keys went to, for the list to bring into view. The
    /// pointer's is in view already, and mustn't move under it.
    @Published private(set) var reached: String?
    /// The button it drops from, in the window.
    var origin = CGRect.zero
    /// Where it begins. The button is only in the bar; beside a sidebar the
    /// panel stands at the edge.
    func leading(_ layout: Preferences.TabOrientation) -> CGFloat { layout == .horizontal ? max(origin.minX - 4, 2 * Glass.gap) : 2 * Glass.gap }
    /// As listed, for the arrow keys.
    var order: [String] = [] {
        didSet {
            guard order != oldValue else { return }
            // The next one takes the place of one that has ended, and the best
            // one that of what no longer fits the words.
            if query.isEmpty, let focus { self.focus = order.nearest(to: focus, from: oldValue) }
            settle()
        }
    }

    /// The tabs beside the list, and a machine to try again.
    let stops = PanelStops()

    /// Where the pointer was at the last key.
    private var rest = NSEvent.mouseLocation

    /// A row that comes to lie under a pointer at rest counts as hovered too, and
    /// would take the focus from the arrow keys.
    func hover(_ id: String, pointer: CGPoint = NSEvent.mouseLocation) {
        if hypot(pointer.x - rest.x, pointer.y - rest.y) > 2 { focus = id }
    }

    func rests(at pointer: CGPoint = NSEvent.mouseLocation) { rest = pointer }

    func toggle(_ state: AppState) {
        // A tab's own window stays with its session.
        if let home = state.home { home.comeForward(); return home.switcher.toggle(home) }
        isOpen ? dismiss() : open(state)
    }

    /// Closed without having gone anywhere.
    func dismiss() {
        if isOpen { Sounds.play(.sessionsClose) }
        close()
    }

    private func open(_ state: AppState) {
        state.makeWay(for: .switcher)
        query = ""
        stops.reset()
        rests()
        // What was just heard of is one Return away.
        let word = News.shared.elsewhere(than: state), known = DetachedSessions.shared.machines.flatMap(\.sessions)
        let told = word?.place.flatMap { p in known.first { $0.panes.contains(p.pane.uuidString) }?.id }
        focus = told ?? state.sessionID.uuidString
        reached = told
        Elsewhere.shared.look(for: state, shown: true)
        isOpen = true
        Sounds.play(.sessionsOpen)
        NSApp.keyWindow?.makeFirstResponder(nil)
    }

    func close() { isOpen = false }

    private func settle() {
        if focus.map(order.contains) != true { focus = order.first }
    }

    func key(_ event: NSEvent, _ state: AppState) -> Bool {
        rests()
        if stops.key(event) { return true }
        if event.modifierFlags.contains(.command), let s = focus.flatMap(Self.session) {
            switch event.keyCode {
            case 15: rename(s, state); return true
            case 36, 76: openApart(s, state); return true
            // In the field it takes away what was typed.
            case 51 where query.isEmpty: end(s, state); return true
            default: break
            }
        }
        switch event.keyCode {
        case 53: query.isEmpty ? dismiss() : (query = "")
        case 125, 126:
            guard !order.isEmpty else { return true }
            let at = focus.flatMap(order.firstIndex) ?? 0
            focus = order[(at + (event.keyCode == 125 ? 1 : -1) + order.count) % order.count]
            reached = focus
            if order.count > 1 { Sounds.play(.sessionMove) }
        case 36, 76: focus.map { go($0, state) }
        default: return false
        }
        return true
    }

    /// Where the picture of the chosen session is in the window.
    var preview = CGRect.zero
    /// Whether there is room for it, and with it for what can be done to the session.
    var hasPreview = false

    func go(_ id: String, _ state: AppState) {
        guard let app = NSApp.delegate as? AppDelegate else { return }
        if id == state.sessionID.uuidString { return dismiss() }
        close()
        if let s = Self.session(id) {
            app.openSession(s, from: preview, instead: state)
        } else {
            state.crossing.start(to: CxRemote.display(id), in: state)
            app.connect(to: id, instead: state)
        }
    }

    private static func session(_ id: String) -> Cx.SessionInfo? { DetachedSessions.shared.machines.flatMap(\.sessions).first { $0.id == id } }

    func rename(_ s: Cx.SessionInfo, _ state: AppState) {
        guard SessionNaming.canName(s) else { return }
        if hasPreview { focus = s.id; return state.naming.begin(s) }
        close()
        state.beginRenameSession(.init(id: s.id, label: s.label, title: s.title))
    }

    func openApart(_ s: Cx.SessionInfo, _ state: AppState) {
        guard s.id != state.sessionID.uuidString else { return }
        close()
        (NSApp.delegate as? AppDelegate)?.openSession(s)
    }

    /// The list stays, for the next one.
    func end(_ s: Cx.SessionInfo, _ state: AppState) {
        if s.id == state.sessionID.uuidString { close(); state.askToEndSession() } else { DetachedSessions.confirmEnd(s) }
    }
}

extension Array where Element: Hashable {
    /// The same one, or that which has moved to its place in what was `old`.
    func nearest(to e: Element, from old: [Element]) -> Element? {
        if contains(e) { return e }
        guard let i = old.firstIndex(of: e) else { return nil }
        let left = Set(self)
        return old[i...].first(where: left.contains) ?? old[..<i].last(where: left.contains)
    }
}

/// What a session is about, in a line.
struct SessionNews: Equatable {
    enum Tone: Equatable { case waiting, news, working, running, quiet }
    let title: String
    private(set) var line: String, tone: Tone
    var agent: AgentTool?

    init(_ s: Cx.SessionInfo, _ panes: [Cx.PaneInfo], word: News.Word? = nil, now: Date = Date()) {
        let first = Elsewhere.foremost(panes)
        let title = s.label ?? Elsewhere.title(of: s, panes)
        self.title = title
        // Its shells went with a restart; what it was is kept.
        guard s.isRunning else { (line, tone) = ("Ended, starts again when opened", .quiet); return }
        guard let first else { (line, tone) = (s.tabs == 1 ? "1 tab" : "\(s.tabs) tabs", .quiet); return }
        if let agent = first.agent {
            self.agent = AgentTool(rawValue: agent.tool) ?? .generic
            // The name may say already what it was asked for.
            let topic = Elsewhere.topic(of: first).flatMap { title.hasPrefix($0) ? nil : ": " + $0 } ?? ""
            switch agent.phase {
            case .attention: (line, tone) = ("Needs you" + topic, .waiting)
            case .working: (line, tone) = ("Working" + topic, .working)
            case .ready: (line, tone) = ("Ready" + topic, .quiet)
            }
        } else if first.running == true, let name = first.command.flatMap({ Running.name(of: $0) }) {
            (line, tone) = ("\(name) is running", .running)
        } else if let last = panes.compactMap(\.changed).max() {
            (line, tone) = ("Idle since " + Self.when(Date(timeIntervalSince1970: last), now), .quiet)
        } else { (line, tone) = ("Idle", .quiet) }
        // Not looked at yet, that is what it is about.
        guard let word, tone != .waiting else { return }
        agent = word.tool == .generic ? nil : word.tool
        line = word.title + (word.about.isEmpty || title.hasPrefix(word.about) ? "" : ": " + word.about)
        tone = word.tone == .asks ? .waiting : .news
    }

    private static func when(_ d: Date, _ now: Date) -> String {
        Calendar.current.isDate(d, inSameDayAs: now) ? d.formatted(date: .omitted, time: .shortened)
            : d.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
    }

    /// Those that wait for the user, then those with news, then what a window
    /// shows, then the rest as they were used, and last those that have ended.
    static func order(_ a: Cx.SessionInfo, _ b: Cx.SessionInfo, news: (Cx.SessionInfo) -> News.Word? = { _ in nil }) -> Bool {
        func rank(_ s: Cx.SessionInfo) -> (Int, Int, Date, Int, Int, Date) {
            let word = news(s)
            return (s.isRunning ? 1 : 0, s.agent?.phase == .attention || word?.tone == .asks ? 2 : word == nil ? 0 : 1, word?.date ?? .distantPast,
                    s.open ? 1 : 0, s.panes.count, s.updated)
        }
        return rank(a) > rank(b)
    }
    /// The one that the window shows is always at the top: from there the rest
    /// is somewhere else.
    static func listed(_ all: [Cx.SessionInfo], here: String, news: (Cx.SessionInfo) -> News.Word? = { _ in nil }) -> [Cx.SessionInfo] {
        let sorted = all.sorted { order($0, $1, news: news) }
        return sorted.filter { $0.id == here } + sorted.filter { $0.id != here }
    }
}

struct Switcher: View {
    @EnvironmentObject private var state: AppState
    @ObservedObject var model: SwitcherModel
    @ObservedObject var naming: SessionNaming
    @ObservedObject private var detached = DetachedSessions.shared
    @ObservedObject private var elsewhere = Elsewhere.shared
    @ObservedObject private var net = TailnetModel.shared
    @ObservedObject private var news = News.shared
    @Environment(\.colorScheme) private var scheme

    private struct Group: Identifiable {
        let machine: DetachedSessions.Machine, sessions: [Cx.SessionInfo]
        var id: String { machine.id }
    }

    private func panes(_ s: Cx.SessionInfo) -> [Cx.PaneInfo] { s.panes.compactMap { detached.pane($0, on: s.host) } }

    /// The window's machine first.
    private var groups: [Group] {
        let here = detached.machines.filter { $0.host == state.host }, rest = detached.machines.filter { $0.host != state.host }
        return (here + rest).compactMap { m in
            let isNamed = matches(MachineName.text(m.host))
            let all = m.error == nil ? m.sessions.filter { isNamed || isNumber($0) || matches(title(of: $0)) } : []
            return all.isEmpty && !isNamed ? nil : Group(machine: m, sessions: SessionNews.listed(all, here: state.sessionID.uuidString) { news.word(of: $0.panes) })
        }
    }
    /// On the network and open to this one, and not used yet.
    private var unused: [String] {
        net.machines.filter { $0.state == .ready }.map(\.host)
            .filter { h in !detached.machines.contains { $0.host == h } && matches(MachineName.text(h)) }
    }
    /// A number is one of a session, not that of its tabs in "and 2 more".
    private func title(of s: Cx.SessionInfo) -> String { Int(model.query) != nil ? s.label ?? "" : SessionNews(s, panes(s)).title }
    private func isNumber(_ s: Cx.SessionInfo) -> Bool { s.number.map(String.init) == model.query }
    private func matches(_ s: String) -> Bool { model.query.isEmpty || s.localizedCaseInsensitiveContains(model.query) }

    var body: some View {
        let groups = groups, unused = unused
        HStack(alignment: .top, spacing: Glass.gap) {
            VStack(spacing: 0) {
                NeonCaretField(text: $model.query, placeholder: "Go to name or number…", fontSize: Theme.ui(14), lightBackground: scheme == .light)
                    .id(naming.ends)
                    .frame(height: Theme.ui(22))
                    .padding(.horizontal, Drop.inset)
                    .padding(.vertical, 13)
                ScrollViewReader { proxy in
                    DropScroll(maxHeight: min(460, max(120, state.tabOverview.paneArea.height - Theme.ui(76)))) {
                        VStack(alignment: .leading, spacing: 14) {
                            ForEach(groups) { g in
                                VStack(alignment: .leading, spacing: 2) {
                                    heading(g.machine)
                                    ForEach(g.sessions) { row($0).id($0.id) }
                                }
                            }
                            ForEach(unused, id: \.self) { host in
                                Button { model.go(host, state) } label: {
                                    HStack {
                                        MachineName(host: host).font(Drop.display(12.5))
                                        Spacer()
                                        Text("Connect").font(Drop.display(11.5, .regular)).foregroundStyle(.secondary)
                                    }
                                    .padding(.horizontal, 10).frame(height: Theme.ui(32))
                                    .glassFill(model.focus == host, hovering: false, in: Self.shape)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.press)
                                .id(host)
                                .onHover { if $0, !naming.isOn { model.hover(host) } }
                            }
                            if groups.isEmpty && unused.isEmpty { DropStatement(symbol: "magnifyingglass", title: "Nothing matches").frame(maxWidth: .infinity) }
                        }
                        .padding(.horizontal, 10)
                        .padding(.bottom, 12)
                    }
                    .onAppear { model.reached.map { proxy.scrollTo($0) } }
                    .onChange(of: model.reached) { _, id in
                        // The first is right under its machine's name.
                        withAnimation(Theme.Spring.snappy) { id.map { proxy.scrollTo($0, anchor: $0 == model.order.first ? .bottom : nil) } }
                    }
                }
            }
            .frame(width: Theme.ui(350))
            .glassPanel()
            if let s = groups.flatMap(\.sessions).first(where: { $0.id == model.focus }) {
                let tabs = elsewhere.tabs(of: s)
                if let width = roomForPreview { preview(s, tabs, width).transition(.opacity) }
            }
        }
        .panelStops(model.stops)
        .animation(Theme.Spring.snappy, value: model.focus)
        .onAppear { model.order = order(groups, unused) }
        .onDisappear { naming.end(keeping: false) }
        .onChange(of: roomForPreview != nil, initial: true) { _, has in model.hasPreview = has }
        // Its number is all that was typed, whatever else has that in its name.
        .onChange(of: model.query) {
            if let s = groups.flatMap(\.sessions).first(where: isNumber) { model.focus = s.id }
        }
        .onChange(of: model.focus) { _, id in
            // The keyboard stays in the field, so VoiceOver isn't told of the row.
            let s = groups.flatMap(\.sessions).first { $0.id == id }
            let said = s.map { SessionNews($0, panes($0), word: news.word(of: $0.panes)) }.map { "\($0.title), \($0.line)" } ?? id.map { MachineName.text($0) }
            if let said { AccessibilityNotification.Announcement(said).post() }
        }
        .onChange(of: order(groups, unused)) { _, new in model.order = new }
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

    /// As large as the window has room for beside the list.
    private var roomForPreview: CGFloat? {
        let left = model.leading(state.prefs.tabOrientation) + Theme.ui(350) + Glass.gap
        return [440, 300].first { left + $0 + 2 * Glass.gap <= state.tabOverview.paneArea.maxX }
    }

    private func preview(_ s: Cx.SessionInfo, _ tabs: [FarTab], _ width: CGFloat) -> some View {
        SwitcherPreview(session: s, tabs: tabs, width: width, model: model, naming: naming) { tab in
            model.close()
            (NSApp.delegate as? AppDelegate)?.openTab(tab, from: model.preview, instead: state)
        } placed: { model.preview = $0 }
    }

    fileprivate static let shape = RoundedRectangle(cornerRadius: Drop.wellRadius, style: .continuous)
    private func order(_ groups: [Group], _ unused: [String]) -> [String] { groups.flatMap { $0.sessions.map(\.id) } + unused }

    private func heading(_ m: DetachedSessions.Machine) -> some View {
        HStack(spacing: 6) {
            MachineName(host: m.host).font(Drop.display(12))
                .foregroundStyle(state.host == m.host ? .primary : .secondary)
            Spacer()
            if m.error != nil {
                Text("Can't be reached").foregroundStyle(.secondary)
                Button("Try Again") { m.host.map(RemoteHosts.shared.refresh) }.buttonStyle(.press).foregroundStyle(.secondary)
                    .panelStop("again " + m.id, "Try \(MachineName.text(m.host)) again", in: Capsule()) { m.host.map(RemoteHosts.shared.refresh) }
            }
        }
        .font(Drop.display(11.5, .regular))
        .padding(.horizontal, 10)
        .frame(height: Theme.ui(26))
        .contextMenu { MachineIconMenu(host: m.host) }
        .accessibilityAddTraits(.isHeader)
    }

    private func row(_ s: Cx.SessionInfo) -> some View {
        let word = self.news.word(of: s.panes), news = SessionNews(s, panes(s), word: word), isHere = s.id == state.sessionID.uuidString, focused = model.focus == s.id
        return Button { model.go(s.id, state) } label: {
            HStack(spacing: 11) {
                SessionThumb(session: s, tab: elsewhere.opening(s, at: word?.place?.pane), size: CGSize(width: 74, height: 46), isHere: isHere)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        SessionNumber(number: s.number)
                        Text(news.title).font(Drop.display(13)).lineLimit(1)
                        if isHere { HereMark() }
                    }
                    HStack(spacing: 5) {
                        if let agent = news.agent { AgentMark(tool: agent, size: 11) }
                        Text(news.line).font(Drop.display(11.5, .regular)).foregroundStyle(news.tone == .waiting || news.tone == .news ? .primary : .secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                switch news.tone {
                case .waiting: Circle().fill(Glass.attention).frame(width: 7, height: 7)
                case .news: Circle().fill(word?.tone.color(scheme) ?? .primary).frame(width: 7, height: 7)
                case .working: DotSphere(size: 16)
                default: EmptyView()
                }
            }
            .padding(7)
            .padding(.trailing, 5)
            .glassFill(focused, hovering: false, in: Self.shape)
            .modifier(NewsGlow(word: word, corner: Drop.wellRadius))
            .contentShape(Rectangle())
        }
        .buttonStyle(.press)
        .onHover { if $0, !naming.isOn { model.hover(s.id) } }
        .contextMenu {
            Button("Open in New Window") { model.openApart(s, state) }.disabled(isHere)
            if SessionNaming.canName(s) { Button("Rename…") { model.rename(s, state) } }
            Divider()
            Button("End Session…", role: .destructive) { model.end(s, state) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(s.number.map { "\($0), " } ?? "")\(news.title), \(news.agent.map { $0.displayName + ", " } ?? "")\(news.line)\(isHere ? ", shown here" : "")")
        .accessibilityAddTraits(focused ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { model.go(s.id, state) }
    }
}

/// The tab a session opens with, small.
private struct SessionThumb: View {
    let session: Cx.SessionInfo
    let tab: FarTab?
    let size: CGSize
    let isHere: Bool
    @ObservedObject private var elsewhere = Elsewhere.shared
    /// A whole screen this small is a grey texture. The starts of the last lines,
    /// larger, tell one session from another.
    static let letter = 4.5

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        ZStack {
            if let tab { FarScreens(tab: tab, texts: elsewhere.texts, theme: elsewhere.theme, font: (nil, Self.letter), gap: 1.5, inset: 3) }
            else { shape.fill(Color.primary.opacity(0.08)) }
        }
        .frame(width: size.width, height: size.height)
        .clipShape(shape)
        .overlay { shape.strokeBorder(Color.primary.opacity(isHere ? 0.85 : 0.16), lineWidth: isHere ? 1.5 : 0.5) }
        .accessibilityHidden(true)
    }
}

/// Its tabs, large enough to read, the one it opens with above the rest.
private struct SwitcherPreview: View {
    let session: Cx.SessionInfo
    let tabs: [FarTab]
    let width: CGFloat
    let model: SwitcherModel
    @ObservedObject var naming: SessionNaming
    let open: (FarTab) -> Void
    /// Where the large picture is, for it to grow from there.
    let placed: (CGRect) -> Void
    @EnvironmentObject private var state: AppState
    @ObservedObject private var elsewhere = Elsewhere.shared
    @Environment(PanelStops.self) private var stops: PanelStops?
    @State private var over: UUID?

    var body: some View {
        let big = tabs.first { $0.id == over } ?? elsewhere.opening(session)
        VStack(alignment: .leading, spacing: 10) {
            heading
            if let big {
                card(big, CGSize(width: width, height: (width * 0.625).rounded()), corner: 12)
                    .background(GeometryReader { geo in
                        let frame = geo.frame(in: .global)
                        Color.clear.onChange(of: frame, initial: true) { _, f in placed(f) }
                    })
                HStack(spacing: 6) {
                    if let agent = big.pane?.agent { AgentMark(tool: AgentTool(rawValue: agent.tool) ?? .generic, size: 13) }
                    Text(big.name).font(Drop.display(12.5)).lineLimit(1)
                    Spacer()
                    Text(counts).font(Drop.display(11.5, .regular)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 4)
            }
            if tabs.count > 1 {
                HStack(spacing: 8) {
                    ForEach(tabs.prefix(width > 400 ? 5 : 3)) { t in
                        Button { open(t) } label: {
                            card(t, CGSize(width: 81, height: 51), corner: 7)
                                .overlay {
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .strokeBorder(Color.primary.opacity(t.id == big?.id && stops?.at == nil ? 0.7 : 0), lineWidth: 1.5)
                                }
                        }
                        .buttonStyle(.press)
                        .onHover { if $0 { over = t.id } }
                        .panelStop(t.id.uuidString, t.name, in: RoundedRectangle(cornerRadius: 7, style: .continuous)) { open(t) }
                        .help(t.name)
                        .accessibilityLabel(t.name)
                    }
                }
            }
        }
        .frame(width: width)
        .padding(12)
        .glassPanel()
        .onChange(of: session.id) { over = nil }
        .onChange(of: stops?.at) { _, at in if let t = tabs.first(where: { $0.id.uuidString == at }) { over = t.id } }
    }

    /// Which one it is, and what can be done to it.
    private var heading: some View {
        HStack(spacing: 2) {
            SessionTitle(session: session, naming: naming)
                .contentShape(Rectangle())
                .onTapGesture(count: 2) { model.rename(session, state) }
            Spacer(minLength: 8)
            if !naming.isOn {
                if SessionNaming.canName(session) { act("pencil", "Rename (⌘R)") { model.rename(session, state) } }
                if session.id != state.sessionID.uuidString { act("macwindow.badge.plus", "Open in New Window (⌘↩)") { model.openApart(session, state) } }
                act("power", "End Session… (⌘⌫)") { model.end(session, state) }
            }
        }
        .padding(.leading, 4)
        .frame(height: 26)
    }

    private func act(_ symbol: String, _ name: String, _ action: @escaping () -> Void) -> some View {
        GlassButton(symbol: symbol, help: name, size: 28, action: action).panelStop(name, name, in: Circle(), press: action)
    }

    private var counts: String {
        let t = session.tabs == 1 ? "1 tab" : "\(session.tabs) tabs", p = session.panes.count
        return p > session.tabs ? "\(t), \(p) panes" : t
    }

    private func card(_ tab: FarTab, _ size: CGSize, corner: CGFloat) -> some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        return FarScreens(tab: tab, texts: elsewhere.texts, theme: elsewhere.theme, font: corner > 10 ? nil : (nil, SessionThumb.letter), gap: corner > 10 ? 3 : 1.5, inset: corner > 10 ? 6 : 2.5)
            .frame(width: size.width, height: size.height)
            .clipShape(shape)
            .overlay { shape.strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.5) }
    }
}
