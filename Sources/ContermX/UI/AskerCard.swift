import CxCore
import SwiftUI

/// An agent that waits: what it was asked for, what it wants to know, and its
/// own answers to choose from. Without a list on its screen there is only the
/// way to it.
struct AskerCard: View {
    let agent: NeedsYou.Agent
    var onOpen: () -> Void = {}
    @EnvironmentObject private var state: AppState
    @State private var hovering = false

    private static let corner: CGFloat = 14
    private static var inset: CGFloat { Theme.ui(10) }

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.ui(8)) {
            Button(action: open) {
                HStack(alignment: .top, spacing: Theme.ui(9)) {
                    AgentMark(tool: agent.tool, size: Theme.ui(15)).frame(width: Theme.ui(18)).padding(.top, 1)
                    VStack(alignment: .leading, spacing: Theme.ui(1)) {
                        Text(agent.about).font(.system(size: Theme.ui(12.5), weight: .semibold)).lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true).multilineTextAlignment(.leading)
                        AgentPlace(agent: agent).font(.system(size: Theme.ui(11)))
                    }
                    Spacer(minLength: 0)
                    Circle().fill(Glass.attention).frame(width: Theme.ui(8), height: Theme.ui(8)).padding(.top, Theme.ui(4))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.press)
            .help("Go to it")
            .accessibilityLabel("\(agent.about), \(agent.whereabouts), needs you. Go to it")
            AskerQuestion(agent: agent, onOpen: open)
        }
        .padding(Self.inset)
        .background {
            let shape = RoundedRectangle(cornerRadius: Self.corner, style: .continuous)
            shape.fill(Theme.ink(0.07, strong: 0.12)).overlay(shape.strokeBorder(Glass.attention.opacity(0.55)))
        }
    }

    private func open() {
        onOpen()
        (NSApp.delegate as? AppDelegate)?.show(agent.place, instead: state)
    }
}

/// The session an agent is in, with the machine and its icon when that is another.
struct AgentPlace: View {
    let agent: NeedsYou.Agent
    @ObservedObject private var icons = MachineIcons.shared

    var body: some View {
        HStack(spacing: Theme.ui(4)) {
            if let host = agent.place.host { Image(systemName: icons.symbol(host)).accessibilityHidden(true) }
            Text(agent.whereabouts)
        }
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}

/// The question of an agent and its answers, each a button.
struct AskerQuestion: View {
    let agent: NeedsYou.Agent
    var onOpen: () -> Void
    @ObservedObject private var needs = NeedsYou.shared

    var body: some View {
        let answer = needs.answers[agent.id]
        VStack(alignment: .leading, spacing: Theme.ui(6)) {
            if answer == .sent {
                note("Answered", symbol: "checkmark")
            } else if let q = needs.questions[agent.id] {
                if !q.about.isEmpty { about(q) }
                Text(q.title).font(.system(size: Theme.ui(12), weight: .medium)).fixedSize(horizontal: false, vertical: true)
                VStack(spacing: Theme.ui(4)) {
                    ForEach(Array(q.options.enumerated()), id: \.offset) { i, option in
                        Button { needs.answer(agent, i) } label: {
                            Text(option).lineLimit(2).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .buttonStyle(AnswerButton())
                        .help(option)
                    }
                }
                .disabled(answer == .sending)
                .opacity(answer == .sending ? 0.5 : 1)
                if answer == .changed { note("Its question has changed", symbol: "arrow.triangle.2.circlepath") }
                if answer == .failed { note("The answer couldn't be sent", symbol: "exclamationmark.triangle") }
            } else {
                Button(action: onOpen) { Text("Waiting for your input").frame(maxWidth: .infinity, alignment: .leading) }
                    .buttonStyle(AnswerButton())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The command to be run or the file to be changed, as on its screen.
    private func about(_ q: AgentQuestion) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            if q.isCut { Text("…").accessibilityLabel("There is more on its screen") }
            ForEach(Array(q.about.enumerated()), id: \.offset) { Text($1).lineLimit(2) }
        }
        .font(.system(size: Theme.ui(11), design: .monospaced))
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Theme.ui(8)).padding(.vertical, Theme.ui(6))
        .background(Theme.ink(0.06, strong: 0.1), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func note(_ text: String, symbol: String) -> some View {
        Label(text, systemImage: symbol).font(.system(size: Theme.ui(11), weight: .medium)).foregroundStyle(.secondary)
    }
}

private struct AnswerButton: ButtonStyle {
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: Theme.ui(12), weight: .medium))
            .padding(.horizontal, Theme.ui(10))
            .padding(.vertical, Theme.ui(6))
            .frame(minHeight: Theme.ui(28))
            .background(Theme.ink(configuration.isPressed ? 0.24 : hovering ? 0.17 : 0.1, strong: 0.3),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}
