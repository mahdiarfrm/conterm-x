import CxCore
import SwiftUI

/// The first launch, over the whole window: one scene that the pages travel
/// through. The light behind, the logo, the terminal and the bar of buttons
/// are there throughout and move; only a page's own words and controls come
/// and go. Return and the arrows are in Main's key monitor.
struct WelcomeStage: View {
    @ObservedObject var flow: WelcomeFlow
    @ObservedObject private var net = TailnetModel.shared
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    /// CONTERM_WELCOME_STILL shows the Reduce Motion version without the
    /// system setting.
    private var still: Bool { reducesMotion || ProcessInfo.processInfo.environment["CONTERM_WELCOME_STILL"] != nil }
    @AccessibilityFocusState private var isOnTitle: Bool

    @State private var hasLanded = false
    @StateObject private var letter = CornerLetter()
    @StateObject private var typist = StageTypist()
    /// The scene as it was, while the front takes it away.
    @State private var old: Dress?
    @State private var sweep: CGFloat = 0
    /// Where the pointer is, -1…1 from the middle.
    @State private var pointer = CGPoint.zero
    @State private var isClear = false
    @State private var swipe = SwipeWatch()

    private var page: WelcomeFlow.Page { flow.page }
    private var dress: Dress { Dress(light: flow.isLight, colors: flow.colors, isBlurred: flow.choices.isBlurred) }

    /// What a choice of look changes on stage.
    private struct Dress: Equatable {
        let light: Bool
        let colors: TerminalColors
        let isBlurred: Bool
    }
    private var isConnected: Bool { flow.pretence.map { $0 == .connected } ?? (net.signIn == .signedIn || net.isReachable) }
    private var isConnecting: Bool {
        if let pretence = flow.pretence { return pretence == .connecting }
        return switch net.signIn {
        case .starting, .browser, .approval, .connecting: !isConnected
        default: false
        }
    }
    /// The X in this Mac's place while it connects, and as its dots leave.
    @State private var link: Swarm.Form?

    var body: some View {
        GeometryReader { geo in
            let place = StageLayout(size: geo.size, page: page, isLeaving: flow.isLeaving)
            ZStack(alignment: .topLeading) {
                scene(place, dress)
                if let old {
                    scene(place, old)
                        .environment(\.isStageSettled, true)
                        .modifier(SlantWipe(progress: sweep, soft: SweepEdge.soft, isAhead: true))
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .transition(.identity)
                    SweepEdge(progress: sweep).transition(.identity)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                guard case .active(let at) = phase, !still else { return withAnimation(StageMotion.travel) { pointer = .zero } }
                withAnimation(.spring(response: 0.6, dampingFraction: 0.9)) {
                    pointer = CGPoint(x: at.x / geo.size.width * 2 - 1, y: at.y / geo.size.height * 2 - 1)
                }
            }
        }
        .clipped()
        .environment(\.isStageStill, still)
        .animation(still ? .easeInOut(duration: 0.2) : StageMotion.travel, value: page)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .onChange(of: page) { isOnTitle = true }
        .onChange(of: dress) { old, _ in sweep(from: old) }
        .task(id: page != .welcome) { if page != .welcome { await typist.typeSession(still: still) } }
        .task(id: isConnecting) {
            let animation = still ? nil : StageMotion.travel
            if isConnecting {
                withAnimation(animation) { link = .connecting }
            } else if link != nil {
                withAnimation(animation) { link = isConnected ? .connected : .lost }
                guard (try? await Task.sleep(for: .seconds(1.6))) != nil else { return }
                withAnimation(animation) { link = nil }
            }
        }
        .task(id: hasAgent) { await typist.typeAgent(hasAgent, still: still) }
        .onChange(of: flow.isLeaving) { leave() }
        .onAppear { swipe.start { $0 ? (flow.isLast ? () : flow.next()) : flow.back() } }
        .onDisappear { swipe.stop() }
        .task { if page != .welcome { hasLanded = true } }
    }

    /// The list of System Settings that was opened from here last.
    @State private var asking: Permissions.Pane?

    private var hasAgent: Bool { page == .agents && flow.choices.agents }

    private func scene(_ place: StageLayout, _ dress: Dress) -> some View {
        ZStack(alignment: .topLeading) {
            backdrop(dress.light)
            Group {
                figures(place, dress.light)
                terminal(place, dress)
                mark(place, dress.light)
                words(place)
                    .id(page)
                    .transition(PageOut(isForward: flow.isForward, still: still))
                bar(place, dress.light)
            }
        }
        .opacity(isClear ? 0 : 1)
        .environment(\.colorScheme, dress.light ? .light : .dark)
        .foregroundStyle(.primary)
    }

    // MARK: - Ground

    private func backdrop(_ light: Bool) -> some View {
        ZStack {
            Color(white: light ? 0.985 : 0.035)
            StageLight(scene: flow.isLeaving ? .away : hasLanded ? .page(page) : .gathered, light: light, still: still)
            StageGrain(light: light)
        }
        .ignoresSafeArea()
    }

    private func sweep(from before: Dress) {
        guard !still else { return }
        var instantly = Transaction()
        instantly.disablesAnimations = true
        withTransaction(instantly) { old = before; sweep = 0 }
        let target = dress
        // The old scene has to be on stage at 0 before the front can move.
        DispatchQueue.main.async {
            withAnimation(StageMotion.sweep) { sweep = 1 } completion: {
                // A later choice has a sweep of its own under way.
                guard dress == target else { return }
                withTransaction(instantly) { old = nil }
            }
        }
    }

    // MARK: - What stays

    private func mark(_ place: StageLayout, _ light: Bool) -> some View {
        let canvas = place.mark, isAway = page != .welcome, isConnecting = isConnecting, still = still, page = page.rawValue
        return ZStack(alignment: .topLeading) {
            StageMark(height: canvas.height, isAway: isAway, hasLetter: !isAway && letter.isHome, light: light) {
                withAnimation(StageMotion.travel) { hasLanded = true }
            }
            .position(x: canvas.midX, y: canvas.midY)
            .accessibilityHidden(isAway)
            cornerGlass(isAway: isAway)
            DotPlayer { now in
                letter.frame(now, home: LetterPlace(in: canvas), corner: StageLayout.corner, isAway: isAway,
                             page: page, isConnecting: isConnecting, still: still)
            }
        }
        .blur(radius: flow.isLeaving && !still ? 14 : 0)
        .opacity(flow.isLeaving ? 0 : 1)
        .allowsHitTesting(false)
    }

    private func cornerGlass(isAway: Bool) -> some View {
        let canvas = StageLayout.corner.canvas
        return GlassLetter(isSharp: letter.isGlass, height: canvas.height)
            .frame(width: canvas.width, height: canvas.height)
            .modifier(SlantWipe(progress: letter.isGlass ? 1 : 0, soft: CornerLetter.soft, from: UnitPoint(x: 0.70, y: 1), to: UnitPoint(x: 0.99, y: 0)))
            .animation(.linear(duration: isAway ? CornerLetter.melting : 0.12), value: letter.isGlass)
            .position(x: canvas.midX, y: canvas.midY)
            .accessibilityHidden(true)
    }

    private func terminal(_ place: StageLayout, _ dress: Dress) -> some View {
        StageTerminal(colors: dress.colors, fontSize: flow.choices.fontSize, isBlurred: dress.isBlurred, isSplit: hasAgent,
                      isEmpty: flow.isLeaving, ticks: typist.session, agentTicks: typist.agent,
                      glint: 250 + Double(page.rawValue) * 65 + pointer.x * 45)
            .animation(still ? nil : StageMotion.arrive, value: hasAgent)
            .scaleEffect(place.terminalScale)
            .rotation3DEffect(.degrees(page == .look ? 4 + pointer.x * 5 : pointer.x * 2), axis: (x: 0, y: -1, z: 0), perspective: 0.5)
            .rotation3DEffect(.degrees(page == .look ? pointer.y * 4 : 0), axis: (x: 1, y: 0, z: 0), perspective: 0.5)
            .position(place.terminal)
            // Its place is the X's while that is there.
            .opacity(page == .welcome || page == .devices && link == .connecting ? 0 : 1)
            .blur(radius: page == .devices && link == .connecting && !still ? 10 : 0)
            .allowsHitTesting(false)
            .accessibilityHidden(page != .look)
    }

    @ViewBuilder
    private func figures(_ place: StageLayout, _ light: Bool) -> some View {
        let area = place.figure
        if page == .devices, !flow.isLeaving {
            StageDevices(isConnected: isConnected && link != .connecting, size: area.size,
                         center: CGSize(width: (StageTerminal.size.width + 10) * place.terminalScale, height: (StageTerminal.size.height + 10) * place.terminalScale))
                .position(x: area.midX, y: area.midY)
                .transition(.scale(scale: 0.7).combined(with: .opacity))
            if let link {
                DotFieldView(form: link, side: min(area.height * 0.42, 260),
                             landing: StageDevices.places(in: area.size))
                    .frame(width: area.width, height: area.height)
                    .position(x: area.midX, y: area.midY)
                    .accessibilityHidden(true)
                    .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
        }
        if page == .agents, !flow.isLeaving {
            StageSphere(isLined: flow.choices.agents, light: light, still: still)
                .frame(width: place.sphere.width, height: place.sphere.height)
                .position(x: place.sphere.midX, y: place.sphere.midY)
                .transition(.scale(scale: 0.5).combined(with: .opacity))
        }
        if page == .access, !flow.isLeaving {
            PermissionIcon(size: min(area.width * 0.5, area.height * 0.5, 220))
                .shadow(color: .black.opacity(0.35), radius: 30, y: 16)
                .offset(x: pointer.x * 8, y: pointer.y * 8)
                .position(x: area.midX, y: area.midY)
                .transition(.scale(scale: 0.7).combined(with: .opacity))
        }
    }

    // MARK: - A page's own

    @ViewBuilder
    private func words(_ place: StageLayout) -> some View {
        Group {
            switch page {
            case .welcome:
                Text("Your shells keep running, even when the window closes.")
                    .font(.system(size: 21, weight: .regular))
                    .foregroundStyle(.primary.opacity(0.8))
                    .modifier(LineIn(order: hasLanded ? 4 : 18, isForward: true))
                    .position(x: place.size.width / 2, y: place.mark.maxY + 44)
            case .look:
                column(place, "Choose a look", "Everything here can be changed later, in Settings.") { look }
            case .devices:
                column(place, "Your devices", "Reach your terminals from any of your machines.") {
                    StageCard {
                        TailscaleAccountRow()
                        TailscaleAccountProblem()
                        if net.canOpen { Divider(); AutoConnectRow(); Divider(); TailscaleOpenRow(); TailscaleOpenProblem() }
                    }
                    .keepsTailscaleCurrent()
                    .modifier(line(2))
                }
            case .agents:
                column(place, "Agents", "See which one needs you, and answer it from anywhere. Claude Code and Codex can open terminals beside yours too.") {
                    // With four agents they are taller than the page of a low window.
                    ViewThatFits(in: .vertical) {
                        StageAgents(flow: flow)
                        ScrollView { StageAgents(flow: flow) }
                    }
                }
            case .access:
                column(place, "Permissions", asking == nil || asking == .notifications
                       ? "macOS asks what the programs in your terminals may do. All of it can wait."
                       : "Drag the icon into the list in System Settings and turn it on. It is listed as cxd, the server your shells belong to.") {
                    StageCard { PermissionRows(asking: $asking) }.modifier(line(2))
                }
            case .ready:
                VStack(spacing: 44) {
                    title("Ready").modifier(line(0))
                    StageKeys().modifier(line(1))
                }
                .position(x: place.size.width / 2, y: place.size.height * 0.44)
            }
        }
        .opacity(flow.isLeaving ? 0 : 1)
        .blur(radius: flow.isLeaving && !still ? 14 : 0)
    }

    private func line(_ order: Int) -> LineIn { LineIn(order: order, isForward: flow.isForward) }

    private func title(_ s: String) -> some View {
        Text(s)
            .font(.system(size: 46, weight: .semibold))
            .tracking(-0.8)
            .accessibilityAddTraits(.isHeader)
            .accessibilityFocused($isOnTitle)
    }

    private func column(_ place: StageLayout, _ name: String, _ about: String,
                        @ViewBuilder _ controls: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            title(name).modifier(line(0))
            Text(about)
                .font(.system(size: 17))
                .foregroundStyle(.primary.opacity(0.8))
                .fixedSize(horizontal: false, vertical: true)
                .modifier(line(1))
            controls().padding(.top, 10)
        }
        .frame(width: place.column.width, height: place.column.height, alignment: .leading)
        .position(x: place.column.midX, y: place.column.midY)
    }

    @ViewBuilder
    private var look: some View {
        let choices = $flow.choices
        VStack(alignment: .leading, spacing: 12) {
            StagePicker(label: "Colors", options: [(.dark, "Dark"), (.light, "Light"), (.matchMac, "Match")]
                            + (flow.start.look == .keep ? [(.keep, "Yours")] : []),
                        selection: Binding(get: { flow.takesOver ? nil : flow.choices.look }, set: { $0.map { flow.choices.look = $0 } }))
                .modifier(line(2))
            StagePicker(label: "Background", options: [(true, "Blur"), (false, "Solid")],
                        selection: Binding(get: { flow.choices.isBlurred }, set: { $0.map { flow.choices.isBlurred = $0 } }))
                .modifier(line(3))
            StageStepper(value: choices.fontSize).disabled(flow.takesOver).opacity(flow.takesOver ? 0.4 : 1)
                .modifier(line(4))
            ForEach(flow.sources, id: \.self) { source in
                let on = flow.choices.look == .use(source)
                Button { withAnimation(StageMotion.quick) { flow.choices.look = on ? flow.start.look : .use(source) } } label: {
                    Label("Use my \(source.rawValue) settings", systemImage: on ? "checkmark.circle.fill" : "circle")
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(StageButtonStyle())
                .accessibilityAddTraits(on ? .isSelected : [])
                .help(source == .ghostty ? "Colors, font and keys, read from Ghostty's config from now on"
                                         : "Colors, font and keys, copied from Conterm's config")
                .modifier(line(5))
            }
        }
    }

    // MARK: - Bar

    private func bar(_ place: StageLayout, _ light: Bool) -> some View {
        ZStack {
            GlassGroup {
                HStack(spacing: 10) {
                    if flow.canGoBack {
                        Button { flow.back() } label: { Image(systemName: "chevron.left") }
                            .buttonStyle(StageButtonStyle())
                            .accessibilityLabel("Back")
                            .transition(.scale(scale: 0.4).combined(with: .opacity))
                    }
                    dots(light)
                }
            }
            .position(x: place.dots.x, y: place.dots.y)
            Button { flow.next() } label: { Text(nextTitle).contentTransition(.numericText()) }
                .buttonStyle(StageButtonStyle(isMain: true))
                .modifier(LineIn(order: page == .welcome ? 20 : 2, isForward: true))
                .position(place.next)
                // Into the bar's row before the terminal comes down beside it.
                .animation(still ? nil : .spring(response: 0.42, dampingFraction: 0.9), value: page)
            if !flow.isLast {
                Button("Skip") { flow.end() }
                    .buttonStyle(.plain)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.8))
                    .accessibilityHint("Closes this and opens your terminal")
                    .position(x: place.size.width - 40, y: 28)
                    .transition(.opacity)
            }
        }
        .opacity(flow.isLeaving ? 0 : 1)
        .offset(y: flow.isLeaving && !still ? 60 : 0)
    }

    private var nextTitle: String {
        switch page {
        case .ready: "Start"
        case .devices where !isConnected: "Not Now"
        default: "Continue"
        }
    }

    private func dots(_ light: Bool) -> some View {
        HStack(spacing: 7) {
            ForEach(WelcomeFlow.Page.allCases, id: \.self) { p in
                // Plain white or black: on glass the system dims its own.
                Capsule().fill((light ? Color.black : .white).opacity(p == page ? 1 : 0.45)).frame(width: p == page ? 26 : 7, height: 7)
            }
        }
        .padding(.horizontal, 16)
        .frame(height: 44)
        .stageGlass()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Page \(page.rawValue + 1) of \(WelcomeFlow.Page.allCases.count)")
    }

    // MARK: - Way out

    /// The light runs off, the terminal grows to the window's size, and the
    /// real one is under it.
    private func leave() {
        withAnimation(still ? .easeOut(duration: 0.2) : .spring(response: 0.75, dampingFraction: 0.9)) { hasLanded = true }
        withAnimation(.easeInOut(duration: still ? 0.3 : 0.5).delay(still ? 0 : 0.5)) { isClear = true } completion: { flow.complete() }
    }
}

/// Where everything is on a page, for a window of this size.
struct StageLayout {
    let size: CGSize
    let page: WelcomeFlow.Page
    let isLeaving: Bool

    private var margin: CGFloat { max(size.width * 0.055, 40) }
    private var barY: CGFloat { size.height - max(size.height * 0.075, 46) }

    /// The words and controls, on the left.
    var column: CGRect {
        let top: CGFloat = 60, bottom = size.height - barY + 34
        return CGRect(x: margin, y: top, width: min(370, size.width * 0.40), height: size.height - top - bottom)
    }
    /// What a page shows, on the right.
    var figure: CGRect {
        let x = column.maxX + margin * 0.8
        return CGRect(x: x, y: 70, width: size.width - x - margin, height: barY - 34 - 70)
    }

    /// The wordmark on the first page.
    var mark: CGRect {
        let height = min(size.width * 0.70 / WelcomeWordmark.aspect, size.height * 0.36), width = height * WelcomeWordmark.aspect
        return CGRect(x: (size.width - width) / 2, y: size.height * 0.40 - height / 2, width: width, height: height)
    }
    /// The X on the others, in line with the window's buttons.
    static let corner = LetterPlace(middle: CGPoint(x: 108, y: 25), side: 29)

    private var fit: CGFloat { min(figure.width / StageTerminal.size.width, figure.height / StageTerminal.size.height) }
    var terminalScale: CGFloat {
        if isLeaving { return max(size.width / StageTerminal.size.width, size.height / StageTerminal.size.height) }
        return switch page {
        case .welcome: fit * 0.8
        case .look: min(fit, 1.25)
        case .devices: min(fit * 0.42, 0.45)
        case .agents: min(fit * 0.80, 0.9)
        case .access, .ready: 0.9
        }
    }
    var terminal: CGPoint {
        if isLeaving { return CGPoint(x: size.width / 2, y: size.height / 2) }
        return switch page {
        case .welcome: CGPoint(x: figure.midX, y: -StageTerminal.size.height * 0.7)
        case .look, .devices: CGPoint(x: figure.midX, y: figure.midY)
        case .agents: CGPoint(x: figure.midX, y: figure.maxY - 20 - StageTerminal.size.height * terminalScale / 2)
        case .access: CGPoint(x: figure.midX, y: -StageTerminal.size.height * 0.7)
        case .ready: CGPoint(x: size.width / 2, y: -StageTerminal.size.height * 0.7)
        }
    }
    /// Over the terminal's upper edge.
    var sphere: CGRect {
        let side = max(figure.height - StageTerminal.size.height * terminalScale + 6, 130)
        return CGRect(x: figure.minX, y: figure.minY - 38, width: figure.width, height: side)
    }

    var dots: CGPoint { page == .welcome ? CGPoint(x: size.width / 2, y: barY) : CGPoint(x: margin + 82, y: barY) }
    var next: CGPoint {
        switch page {
        case .welcome: CGPoint(x: size.width / 2, y: mark.maxY + 122)
        default: CGPoint(x: size.width - margin - 62, y: barY)
        }
    }
}

/// What agents may say and do here: a switch for the status of each one that is on
/// this Mac, and the one for the skill.
struct StageAgents: View {
    @ObservedObject var flow: WelcomeFlow

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !flow.found.isEmpty {
                StageCard {
                    LabeledContent {
                        VStack(alignment: .leading, spacing: 10) { ForEach(flow.found, id: \.self) { status(of: $0) } }
                    } label: {
                        Text("Show status in panes")
                        Text("Whether an agent works, is ready or needs you. Adds hooks or a plugin to its settings.")
                    }
                }
                .modifier(LineIn(order: 2, isForward: flow.isForward))
            }
            StageCard {
                let canUse = !CxSkill.folders(home: InstanceState.userHome).isEmpty
                Toggle(isOn: $flow.choices.agents) {
                    SettingLabel(.cxSkill, canUse
                        ? "Adds a skill named cx and a hook to their settings. Ask them to open a split, run a command or read its output."
                        : "Neither is set up on this Mac yet. Once one is, turn this on in Settings, under Agents.")
                }
                .disabled(!canUse)
            }
            .modifier(LineIn(order: 3, isForward: flow.isForward))
        }
    }

    private func status(of agent: AgentIntegration) -> some View {
        let on = Binding { flow.choices.status.contains(agent) } set: { on in
            withAnimation(StageMotion.quick) { if on { flow.choices.status.insert(agent) } else { flow.choices.status.remove(agent) } }
        }
        return Toggle(isOn: on) {
            Text(SettingsEntry.entry(agent.entry).title).font(.system(size: 14))
            // It runs no hook before that, and the switch would seem to do nothing.
            if agent == .codex, on.wrappedValue, !flow.start.status.contains(.codex) {
                Text("Then type /hooks in Codex and trust the Conterm X entries.")
            }
        }
        .accessibilityHint("Shows in its pane whether it works, is ready or needs you")
    }
}

/// The terminal's text size, in a pill.
private struct StageStepper: View {
    @Binding var value: Double

    var body: some View {
        HStack(spacing: 2) {
            step(-1, "minus")
            Text("\(Int(value)) pt")
                .font(.system(size: 14, weight: .medium)).monospacedDigit()
                .contentTransition(.numericText(value: value))
                .frame(width: 52)
            step(1, "plus")
        }
        .padding(4)
        .stageGlass()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Text size")
        .accessibilityValue("\(Int(value)) points")
        .accessibilityAdjustableAction { change($0 == .increment ? 1 : -1) }
    }

    private func change(_ by: Double) {
        withAnimation(StageMotion.quick) { value = min(max(value + by, FontCatalog.minSize), FontCatalog.maxSize) }
    }

    private func step(_ by: Double, _ symbol: String) -> some View {
        Button { change(by) } label: {
            Image(systemName: symbol).font(.system(size: 13, weight: .semibold)).frame(width: 36, height: 36).contentShape(Circle())
        }
        .buttonStyle(.plain)
        .named(by > 0 ? "Larger Text" : "Smaller Text")
    }
}

/// Two fingers across the trackpad: one page a swipe.
@MainActor
final class SwipeWatch {
    private var monitor: Any?
    private var travelled: CGFloat = 0
    private var isSpent = false

    func start(_ go: @escaping (_ forward: Bool) -> Void) {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            guard let self, event.hasPreciseScrollingDeltas else { return event }
            if event.phase == .began { travelled = 0; isSpent = false }
            guard event.phase == .changed, !isSpent, abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) else { return event }
            travelled += event.scrollingDeltaX
            if abs(travelled) > 70 { isSpent = true; go(travelled < 0) }
            return event
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }
}
