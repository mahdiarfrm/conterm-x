import CxCore
import SwiftUI

/// About the window's session: what happened in it, who else may see it and
/// where copies of it are.
struct SessionPanel: View {
    @EnvironmentObject private var state: AppState
    @StateObject private var details: SessionDetails
    @State private var page: SessionPage

    init(_ page: SessionPage, of state: AppState) {
        _page = State(initialValue: page)
        _details = StateObject(wrappedValue: SessionDetails(state))
    }

    var body: some View {
        BriefingCard(width: Theme.ui(560)) {
            VStack(alignment: .leading, spacing: 0) {
                DropHeader(title: state.sessionLabel ?? "Session", onClose: { state.closeSessionPanel() }) {
                    DropContext(line)
                } controls: {
                    if page == .timeline {
                        DropButton(title: "Undo", symbol: "arrow.uturn.backward") { details.undo() }
                            .help("Take back the last change to the layout")
                        DropButton(title: "Redo", symbol: "arrow.uturn.forward") { details.undo(again: true) }
                    }
                }
                DropChoice(selection: $page, options: SessionPage.allCases.map { ($0, $0.title) })
                    .padding(.horizontal, Drop.inset)
                    .padding(.bottom, 14)
                Group {
                    switch page {
                    case .timeline: SessionTimeline(details: details)
                    case .sharing: SessionSharing(details: details)
                    case .copies: SessionCopies(details: details)
                    }
                }
                .disabled(details.doing != nil)
                .frame(height: 380, alignment: .top)
                if let problem = details.problem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                        .font(Drop.display(12, .regular))
                        .foregroundStyle(Drop.warn)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, Drop.inset)
                        .padding(.top, 12)
                }
            }
            .padding(.bottom, Drop.inset)
        }
        // Stops with the panel.
        .task {
            while !Task.isCancelled {
                await details.refresh()
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    private var line: String {
        if let doing = details.doing { return doing + "…" }
        let panes = state.tabs.reduce(0) { $0 + $1.paneTree.root.leaves().count }
        return [state.host.map { "on \(CxRemote.display($0))" }, "\(state.tabs.count) tab\(state.tabs.count == 1 ? "" : "s")",
                "\(panes) pane\(panes == 1 ? "" : "s")"].compactMap { $0 }.joined(separator: "  ·  ")
    }
}

// MARK: - Timeline

private struct SessionTimeline: View {
    @EnvironmentObject private var state: AppState
    @ObservedObject var details: SessionDetails

    /// The newest first, under the day they were on.
    private var days: [(day: Date, moments: [(id: Int, moment: Cx.Moment)])] {
        let all = Array((details.moments ?? []).enumerated()).reversed().map { (id: $0.offset, moment: $0.element) }
        return Dictionary(grouping: all) { Calendar.current.startOfDay(for: Date(timeIntervalSince1970: $0.moment.at)) }
            .sorted { $0.key > $1.key }.map { ($0.key, $0.value) }
    }

    var body: some View {
        if let moments = details.moments {
            if moments.isEmpty {
                DropStatement(symbol: "calendar.day.timeline.left", title: "Nothing has happened yet",
                              message: "Commands, agents and changes to the layout are listed here.")
            } else {
                ScrollViewReader { proxy in ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(days, id: \.day) { day in
                            DropEyebrow(day.day.formatted(.dateTime.weekday(.wide).day().month()))
                                .padding(.horizontal, 10)
                                .padding(.top, 10)
                                .padding(.bottom, 4)
                            ForEach(day.moments, id: \.id) { m in
                                MomentRow(moment: m.moment, isRedo: isRedo(m.moment), isMarked: state.moments.at == Self.stop(m.id), name: name, branch: branch)
                                    .id(Self.stop(m.id))
                            }
                        }
                    }
                    .padding(6)
                }
                .onChange(of: state.moments.at) { _, at in if let at { proxy.scrollTo(at) } } }
                .dropWell()
                .clipShape(RoundedRectangle(cornerRadius: Drop.wellRadius, style: .continuous))
                .padding(.horizontal, Drop.inset)
                // Built as they come into sight, so the rows can't say themselves that they are there.
                .onChange(of: moments.count, initial: true) { _, n in state.moments.order = (0..<n).reversed().map(Self.stop) }
                .onChange(of: state.moments.presses) {
                    if details.doing == nil, let at = moments.indices.first(where: { Self.stop($0) == state.moments.at }) { branch(moments[at]) }
                }
                .onDisappear { state.moments.order = [] }
            }
        } else if details.problem == nil {
            DotMotion(.columns, size: 44).frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private static func stop(_ i: Int) -> String { "moment \(i)" }

    private func isRedo(_ m: Cx.Moment) -> Bool {
        m.change.map { SessionDetails.isRedo($0, in: details.moments ?? []) } ?? false
    }

    private func name(_ id: String) -> String {
        guard let pane = UUID(uuidString: id).flatMap(state.pane) else { return "a pane" }
        let shown = pane.blockTitle ?? pane.cwd.map { $0 == InstanceState.userHome ? "~" : ($0 as NSString).lastPathComponent }
        return shown.map { "“\($0)”" } ?? "a pane"
    }

    private func branch(_ m: Cx.Moment) {
        let host = state.host
        details.branch(at: m.number) { new in
            state.closeSessionPanel()
            (NSApp.delegate as? AppDelegate)?.openSession(new, on: host)
        }
    }
}

private struct MomentRow: View {
    let moment: Cx.Moment
    let isRedo: Bool
    /// By the arrow keys, as `hovering` is by the pointer.
    let isMarked: Bool
    let name: (String) -> String
    let branch: (Cx.Moment) -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 10) {
            mark
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(isBad ? AnyShapeStyle(Drop.bad) : AnyShapeStyle(.secondary))
                .frame(width: 16)
                .accessibilityHidden(true)
            Text(title)
                .font(moment.event == "command" ? Drop.mono(12) : Drop.display(12.5, .regular))
                .lineLimit(1)
                .truncationMode(.tail)
                .help(title)
            Spacer(minLength: 8)
            if hovering || isMarked {
                DropButton(title: "Branch") { branch(moment) }
                    .help("Open another session that begins as this one was then")
            } else if let detail {
                Text(detail).font(Drop.display(11.5, .regular)).foregroundStyle(isBad ? AnyShapeStyle(Drop.bad) : AnyShapeStyle(.secondary))
            }
            Text(Date(timeIntervalSince1970: moment.at).formatted(date: .omitted, time: .shortened))
                .font(Drop.display(11.5, .regular)).monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .frame(height: Theme.ui(30))
        .glassFill(isMarked, hovering: hovering, in: RoundedRectangle(cornerRadius: Drop.wellRadius - 6, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onChange(of: isMarked) { _, on in
            if on { AccessibilityNotification.Announcement([title, detail].compactMap { $0 }.joined(separator: ", ")).post() }
        }
        .contextMenu {
            Button("Branch from Here") { branch(moment) }
            if moment.event == "command", let text = moment.text {
                Button("Copy Command") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(text, forType: .string)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isMarked ? .isSelected : [])
        .accessibilityAction(named: "Branch from here") { branch(moment) }
    }

    private var isBad: Bool { moment.event == "command" && moment.status != 0 }
    private var title: String {
        if moment.event == "command" { return moment.command }
        if moment.event == "agent" { return SessionDetails.agentWords(moment.text).upperFirst }
        // Two panes in one folder go by the same name.
        if let c = moment.change, c.undoes == nil, c.kind == .place, let p = c.pane, let other = c.other, name(p) == name(other) {
            return "Split \(name(other))"
        }
        let words = moment.words(name)
        return isRedo ? "Redo" + words.dropFirst("undo".count) : words.upperFirst
    }
    private var detail: String? {
        guard moment.event == "command" else { return nil }
        return [moment.status == 0 ? nil : "status \(moment.status ?? -1)", moment.took].compactMap { $0 }.joined(separator: ", ")
    }
    /// The server records an agent as its name and what it did.
    @ViewBuilder private var mark: some View {
        if moment.event == "agent", let tool = moment.text?.split(separator: " ").first.flatMap({ AgentTool(rawValue: String($0)) }), tool != .generic {
            AgentMark(tool: tool, size: 13)
        } else {
            Image(systemName: symbol)
        }
    }
    private var symbol: String {
        switch moment.event {
        case "command": isBad ? "xmark" : "checkmark"
        case "agent": "ellipsis.bubble"
        case "exited": "stop.circle"
        default: isRedo ? "arrow.uturn.forward" : moment.change?.undoes != nil ? "arrow.uturn.backward" : "rectangle.split.2x1"
        }
    }
}

private extension String {
    var upperFirst: String { prefix(1).uppercased() + dropFirst() }
}

// MARK: - Sharing

private struct SessionSharing: View {
    @ObservedObject var details: SessionDetails
    @ObservedObject private var net = TailnetModel.shared
    @State private var who = ""
    @State private var typing = false
    @State private var span: TimeInterval? = 3600

    private var isOpen: Bool { net.here?.on == true }

    var body: some View {
        if let host = details.host {
            DropStatement(symbol: "person.2", title: "Shared from where it runs",
                          message: "This session is kept on \(CxRemote.display(host)). Share it from Conterm X there, or with cx share.")
        } else {
            VStack(alignment: .leading, spacing: Drop.sectionGap) {
                VStack(alignment: .leading, spacing: 10) {
                    DropEyebrow("Share with somebody")
                    PanelField("Their login in Tailscale", text: $who, onSubmit: share)
                    HStack(spacing: 14) {
                        DropChoice(selection: $typing, options: [(false, "Watch"), (true, "Watch and Type")])
                        Spacer(minLength: 0)
                        DropChoice(selection: $span, options: [(3600, "1 Hour"), (86400, "1 Day"), (nil, "No End")])
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(typing ? "Whoever types in a shell can do all that you can on this Mac."
                                    : "They see every pane of this session with its whole history, also those opened later, and can't type.")
                            .font(Drop.display(12, .regular))
                            .foregroundStyle(typing ? AnyShapeStyle(Drop.warn) : AnyShapeStyle(.secondary))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        DropButton(title: "Share", prominent: true, action: share)
                            .disabled(login.isEmpty)
                    }
                }
                if !details.shares.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        DropEyebrow("Who may see it")
                        ForEach(details.shares, id: \.who) { s in
                            PanelRow(symbol: s.here == true ? "eye.fill" : "person", title: s.who, detail: says(s)) {
                                DropButton(title: "Stop") { details.stopSharing(with: s.who) }
                            }
                        }
                    }
                    if isOpen, let name = net.here?.name {
                        HStack(spacing: 10) {
                            Text("They connect with  cx -S ts://\(name) ls").font(Drop.display(12, .regular)).foregroundStyle(.secondary)
                                .textSelection(.enabled)
                            Spacer(minLength: 0)
                        }
                    }
                }
                if !isOpen, net.wasAsked {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text("Nobody gets in until this Mac is open to your Tailscale network.")
                            .font(Drop.display(12, .regular)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        DropButton(title: "Open Settings") { SettingsModel.shared.show(.machines) }
                    }
                }
            }
            .padding(.horizontal, Drop.inset)
            .keepsTailscaleCurrent()
        }
    }

    private var login: String { who.trimmingCharacters(in: .whitespaces) }
    private func share() {
        guard !login.isEmpty else { return }
        details.share(with: login, typing: typing, for: span)
        who = ""
    }
    private func says(_ s: Cx.Share) -> String {
        [s.typing ? "Watches and types" : "Watches", s.here == true ? "here now" : nil,
         s.until.map { "until \($0.formatted(date: Calendar.current.isDateInToday($0) ? .omitted : .abbreviated, time: .shortened))" }]
            .compactMap { $0 }.joined(separator: ", ")
    }
}

// MARK: - Copies

private struct SessionCopies: View {
    @EnvironmentObject private var state: AppState
    @ObservedObject var details: SessionDetails
    @ObservedObject private var net = TailnetModel.shared
    @ObservedObject private var remote = RemoteHosts.shared
    @State private var other = ""

    /// Those on Tailscale that let this one in, and those that were used before.
    private var machines: [String] {
        let known = net.machines.filter { $0.state == .ready }.map(\.host)
        return (known + remote.hosts.keys.sorted().filter { !known.contains($0) }).filter { $0 != details.host }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Drop.sectionGap) {
                if let c = details.copied {
                    PanelRow(symbol: "checkmark", title: c.host.isEmpty ? "Copied to this Mac" : "Copied to \(CxRemote.display(c.host))",
                             detail: "The two go their own ways from here") {
                        DropButton(title: "Open", prominent: true) {
                            state.closeSessionPanel()
                            (NSApp.delegate as? AppDelegate)?.openSession(c.session, on: c.host.isEmpty ? nil : c.host)
                        }
                    }
                }
                if !details.mirrors.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        DropEyebrow("Kept up to date")
                        ForEach(details.mirrors, id: \.id) { m in
                            PanelRow(symbol: "arrow.triangle.2.circlepath", title: CxRemote.display(m.to ?? ""), detail: says(m),
                                     isBad: m.problem != nil) {
                                // One that was opened there stays, so nothing is lost by it.
                                DropButton(title: m.taken == true ? "Stop" : "Stop…") {
                                    m.taken == true ? details.stopKeeping(m) : confirmStop(m)
                                }
                            }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    DropEyebrow("Copy to")
                    if details.host != nil {
                        PanelRow(symbol: MachineIcons.shared.symbol(nil), title: "This Mac", detail: nil) { DropButton(title: "Copy") { details.copy(to: nil) } }
                    }
                    ForEach(machines, id: \.self) { m in
                        PanelRow(symbol: MachineIcons.shared.symbol(m), title: CxRemote.display(m), detail: nil) { actions(m) }
                    }
                    HStack(spacing: 8) {
                        PanelField("Another machine, as for ssh", text: $other) {}
                        if CxRemote.isValid(typed), !machines.contains(typed) { actions(typed) }
                    }
                    .padding(.top, 4)
                }
                Text("Copy takes the session as it is now: tabs, folders and the history of each terminal. Keep also goes on "
                    + "sending what changes, so that it can go on there when this machine is lost. Running programs stay here.")
                    .font(Drop.display(12, .regular)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, Drop.inset)
        }
        .keepsTailscaleCurrent()
    }

    private var typed: String { other.trimmingCharacters(in: .whitespaces) }

    private func confirmStop(_ m: Cx.Mirror) {
        let there = CxRemote.display(m.to ?? "")
        DropAlert(topic: "Copies", title: "Stop and delete the copy?",
                  message: "The copy on \(there) is removed. This session and what runs in it stay as they are.",
                  tone: .bad, buttons: ["Stop and Delete", "Cancel"]).ask { if $0 == 0 { details.stopKeeping(m) } }
    }

    @ViewBuilder private func actions(_ host: String) -> some View {
        DropButton(title: "Copy") { details.copy(to: host) }
        // A server sends only what it keeps itself.
        if details.host == nil, !details.mirrors.contains(where: { $0.to == host && $0.taken != true }) {
            DropButton(title: "Keep") { details.keep(on: host) }
                .help("Copy it, and keep the copy up to date")
        }
    }

    private func says(_ m: Cx.Mirror) -> String {
        if m.taken == true { return "Opened there, and goes its own way since" }
        if let p = m.problem { return p }
        guard let at = m.at else { return "Sending it for the first time" }
        let then = Date(timeIntervalSince1970: at)
        return then.timeIntervalSinceNow > -60 ? "As it is here" : "As it was \(then.formatted(.relative(presentation: .named)))"
    }
}

// MARK: - Parts

private struct PanelRow<Actions: View>: View {
    let symbol: String
    let title: String
    let detail: String?
    var isBad = false
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary).frame(width: 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(Drop.display(12.5, .medium)).lineLimit(1)
                if let detail {
                    Text(detail).font(Drop.display(11.5, .regular)).foregroundStyle(isBad ? AnyShapeStyle(Drop.warn) : AnyShapeStyle(.secondary))
                        .lineLimit(2)
                }
            }
            Spacer(minLength: 8)
            actions
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(minHeight: 42)
        .dropWell(Drop.wellRadius - 4)
    }
}

private struct PanelField: View {
    let placeholder: String
    @Binding var text: String
    let onSubmit: () -> Void

    init(_ placeholder: String, text: Binding<String>, onSubmit: @escaping () -> Void) {
        self.placeholder = placeholder
        _text = text
        self.onSubmit = onSubmit
    }

    var body: some View {
        TextField(placeholder, text: $text)
            .textFieldStyle(.plain)
            .autocorrectionDisabled()
            .font(Drop.display(13, .regular))
            .onSubmit(onSubmit)
            .padding(.horizontal, 12)
            .frame(height: Theme.ui(30))
            .background(Capsule().fill(Color.primary.opacity(0.08)))
    }
}
