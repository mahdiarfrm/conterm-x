import CxCore
import SwiftUI

/// The first launch, over the whole window: a page at a time in one column,
/// with the buttons in the same place on each. Return goes on
/// and Esc back (the key monitor in Main).
struct WelcomeView: View {
    @ObservedObject var flow: WelcomeFlow
    @Environment(\.accessibilityReduceMotion) private var still
    @AccessibilityFocusState private var onTitle: Bool

    var body: some View {
        VStack(spacing: 0) {
            page
                .id(flow.page)
                .transition(still ? .opacity : .asymmetric(
                    insertion: .opacity.combined(with: .offset(x: flow.isForward ? 24 : -24)),
                    removal: .opacity))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            footer
        }
        .frame(maxWidth: 480, maxHeight: 580)
        .padding(.horizontal, 24)
        .padding(.vertical, 32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .topTrailing) {
            if !flow.isLast {
                Button("Skip") { flow.end() }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 17)
                    .accessibilityHint("Closes this and opens your terminal")
            }
        }
        .background(Theme.dynamic(light: NSColor(white: 0.97, alpha: 1), dark: NSColor(white: 0.07, alpha: 1)))
        .animation(.easeOut(duration: still ? 0.15 : 0.3), value: flow.page)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .onChange(of: flow.page, initial: true) { onTitle = true }
    }

    @ViewBuilder
    private var page: some View {
        switch flow.page {
        case .welcome: hello
        case .look: WelcomeLook(flow: flow, title: heading("Choose a look", "You can change it any time in Settings."))
        case .devices: devices
        case .agents: agents
        case .ready: ready
        }
    }

    // MARK: - Pages

    private var hello: some View {
        VStack(spacing: 28) {
            // The letter fills the right end of its canvas.
            GlassLetter(isSharp: true)
                .frame(width: 132 * WelcomeWordmark.aspect, height: 132)
                .frame(width: 132, alignment: .trailing)
                .accessibilityHidden(true)
            heading("Conterm X", "Your shells keep running, even when the window closes.")
        }
    }

    private var devices: some View {
        VStack(spacing: 20) {
            heading("Your devices", "Reach your terminals from any of your machines.")
            WelcomeDevices()
        }
    }

    private var agents: some View {
        let canUse = !CxSkill.folders(home: InstanceState.userHome).isEmpty
        return VStack(spacing: 20) {
            heading("Agents", "Claude Code and Codex can open terminals beside yours.")
            Form {
                Toggle(isOn: $flow.choices.agents) {
                    SettingLabel(.cxSkill, canUse
                        ? "Adds a skill named cx to their settings. With it they can open splits, run commands and read output."
                        : "Neither is set up on this Mac yet. Once one is, turn this on in Settings, under Agents.")
                }
                .disabled(!canUse)
            }
            .welcomeForm()
        }
    }

    private var ready: some View {
        VStack(spacing: 28) {
            heading("Ready", "Three shortcuts worth knowing.")
            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 16) {
                shortcut("⌘K", "Find any command, session or machine")
                shortcut("⌘D", "Split the terminal")
                shortcut("⇧⌘A", "See what your agents are doing")
            }
        }
    }

    private func shortcut(_ keys: String, _ what: String) -> some View {
        GridRow {
            Text(keys)
                .font(.system(.title3, design: .rounded).weight(.medium))
                .gridColumnAlignment(.trailing)
            Text(what).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    private func heading(_ title: String, _ line: String) -> some View {
        VStack(spacing: 8) {
            Text(title)
                .font(.largeTitle.weight(.semibold))
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($onTitle)
            Text(line)
                .font(.title3)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: - Footer

    private var footer: some View {
        ZStack {
            HStack(spacing: 8) {
                ForEach(WelcomeFlow.Page.allCases, id: \.self) { page in
                    Circle().fill(.primary.opacity(page == flow.page ? 0.8 : 0.2)).frame(width: 6, height: 6)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Page \(flow.page.rawValue + 1) of \(WelcomeFlow.Page.allCases.count)")
            HStack {
                if flow.canGoBack {
                    Button("Back") { flow.back() }.welcomeButton()
                }
                Spacer()
                WelcomeNext(flow: flow)
            }
        }
        .controlSize(.large)
        .frame(height: 44)
    }
}

/// The one main button.
private struct WelcomeNext: View {
    @ObservedObject var flow: WelcomeFlow
    @ObservedObject private var net = TailnetModel.shared

    private var title: String {
        switch flow.page {
        case .ready: "Start"
        case .devices where !WelcomeDevices.isSet(net): "Not Now"
        default: "Continue"
        }
    }

    var body: some View {
        Button { flow.next() } label: { Text(title).frame(minWidth: 72) }
        .welcomeButton(isMain: title != "Not Now")
        .keyboardShortcut(.defaultAction)
    }
}

private struct WelcomeLook: View {
    @ObservedObject var flow: WelcomeFlow
    let title: AnyView

    init(flow: WelcomeFlow, title: some View) {
        self.flow = flow
        self.title = AnyView(title)
    }

    var body: some View {
        VStack(spacing: 20) {
            title
            TerminalSample(colors: flow.colors, fontSize: flow.choices.fontSize)
                .frame(minHeight: 100, maxHeight: 170)
            Form {
                Picker("Colors", selection: $flow.choices.look) {
                    Text("Dark").tag(WelcomeFlow.Look.dark)
                    Text("Light").tag(WelcomeFlow.Look.light)
                    Text("Match the Mac").tag(WelcomeFlow.Look.matchMac)
                    if flow.start.look == .keep { Text("Yours").tag(WelcomeFlow.Look.keep) }
                }
                .pickerStyle(.segmented)
                .disabled(flow.takesOver)
                LabeledContent("Text size") {
                    HStack {
                        Text("\(Int(flow.choices.fontSize)) pt").monospacedDigit().accessibilityHidden(true)
                        Stepper("Text size", value: $flow.choices.fontSize, in: FontCatalog.minSize...FontCatalog.maxSize)
                            .labelsHidden()
                            .accessibilityValue("\(Int(flow.choices.fontSize)) points")
                    }
                }
                .disabled(flow.takesOver)
                ForEach(flow.sources, id: \.self) { source in
                    Toggle(isOn: Binding(get: { flow.choices.look == .use(source) },
                                         set: { flow.choices.look = $0 ? .use(source) : flow.start.look })) {
                        Text("Use my \(source.rawValue) settings")
                        Text(source == .ghostty ? "Colors, font and keys, read from Ghostty's config from now on."
                                                : "Colors, font and keys, copied from Conterm's config.")
                    }
                }
            }
            .welcomeForm()
        }
    }
}

extension View {
    /// Rows on the page's own ground, as wide as its column: a grouped form
    /// keeps 20 points on each side for itself, and some above.
    func welcomeForm() -> some View {
        formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .contentMargins(.vertical, 0, for: .scrollContent)
            .scrollBounceBehavior(.basedOnSize)
            .padding(.horizontal, -20)
            .padding(.top, -12)
    }

    @ViewBuilder
    func welcomeButton(isMain: Bool = false) -> some View {
        if #available(macOS 26, *) {
            if isMain { buttonStyle(.glassProminent) } else { buttonStyle(.glass) }
        } else {
            if isMain { buttonStyle(.borderedProminent) } else { buttonStyle(.bordered) }
        }
    }
}
