import CxCore
import SwiftUI

/// A connection in dots: an X that waves run through until it is made. Its
/// waves don't repeat within a minute, so unlike `DotSphere` it can't be
/// played from frames drawn once; it is drawn while it is on screen.
struct DotMark: View {
    var size: CGFloat = 28
    var form = Swarm.Form.connecting
    let label: String

    var body: some View {
        Color.clear.frame(width: size, height: size)
            // Room for dots that are pushed or thrown out of the letter.
            .overlay { DotFieldView(form: form, side: size).padding(-size * 0.35) }
            .accessibilityElement()
            .accessibilityLabel(label)
    }
}

/// The dots, drawn anywhere in the space it is given.
struct DotFieldView: View {
    let form: Swarm.Form
    let side: CGFloat
    /// Once connected, the dots fly to these places and are gone.
    var landing: [CGPoint] = []
    @State private var swarm = Swarm()
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        DotPlayer { now in
            let middle = CGPoint(x: now.size.width / 2, y: now.size.height / 2)
            let pointer = now.pointer.map { CGPoint(x: ($0.x - middle.x) / side * 2, y: ($0.y - middle.y) / side * 2) }
            swarm.advance(to: now.time, form: form, side: side, finger: side >= 90 ? pointer : nil, calm: still)
            // Small marks move too little for more frames to show.
            return .init(dots: swarm.dots(around: middle, landing: landing), rate: still ? 20 : side < 56 ? 30 : 60)
        }
        .allowsHitTesting(false)
    }
}

/// The panes that are cut off from their machine, for what shows a pane without
/// drawing it.
@MainActor
final class CutOffPanes: ObservableObject {
    static let shared = CutOffPanes()
    @Published private(set) var all: Set<UUID> = []
    func set(_ id: UUID, _ isCutOff: Bool) {
        guard all.contains(id) != isCutOff else { return }
        if isCutOff { all.insert(id) } else { all.remove(id) }
    }
    func contains(_ tab: Tab) -> Bool { !all.isEmpty && tab.paneTree.root.leaves().contains { all.contains($0.id) } }
}

/// Another machine is being reached again.
struct LinkMark: View {
    var size: CGFloat = 18
    var body: some View { DotMotion(.twist, size: Theme.ui(size)) }
}

/// Over a pane whose shell is on another machine: the X while that is being
/// reached, and a moment longer to show that it was.
struct PaneConnection: View {
    @ObservedObject var pane: Pane
    let machine: String?
    @EnvironmentObject private var state: AppState
    @State private var form: Swarm.Form?
    /// It was there before, and what it showed last is still to be read.
    @State private var isAgain = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        ZStack {
            if let form, isAgain {
                if form != .connected {
                    RoundedRectangle(cornerRadius: Theme.paneCorner, style: .continuous).fill(.black.opacity(0.4)).transition(.opacity)
                }
                Reconnecting(form: form, machine: machine, error: machine.flatMap { RemoteHosts.shared.hosts[$0]?.error }, takesKeys: !(pane.content is EditorHost))
                    .padding(Theme.ui(20))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .transition(still ? .opacity : .offset(y: 16).combined(with: .opacity))
            } else if let form {
                DotMark(size: 150, form: form, label: form == .connecting ? "Connecting" : form == .lost ? "Connection lost" : "Connected")
                    .transition(still ? .opacity : .scale(scale: 0.8).combined(with: .opacity))
            }
        }
        .allowsHitTesting(false)
        // Under the picture of a session that is on its way, nobody sees it.
        .task(id: state.isArriving ? nil : pane.link) {
            if state.isArriving { return }
            if pane.link == .connecting {
                // Most answer at once; those shouldn't flash.
                guard (try? await Task.sleep(for: .milliseconds(300))) != nil else { return }
                isAgain = pane.drawn != nil
                withAnimation(Theme.Spring.snappy) { form = .connecting }
            } else if form != nil {
                withAnimation(Theme.Spring.snappy) { form = pane.link == .lost ? .lost : .connected }
                guard (try? await Task.sleep(for: .milliseconds(isAgain ? 900 : 700))) != nil else { return }
                withAnimation(Theme.Spring.snappy) { form = nil }
            }
        }
    }
}

/// Says over a terminal that stands still why it does, near where one types.
private struct Reconnecting: View {
    let form: Swarm.Form
    let machine, error: String?
    /// A key makes it try at once.
    let takesKeys: Bool
    @State private var takesLong = false

    private var name: String { MachineName.text(machine) }
    private var title: String {
        switch form {
        case .connected: "Connected to \(name)"
        case .lost: "Not connected to \(name)"
        default: "Reconnecting to \(name)…"
        }
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            card(words: true)
            card(words: false)
        }
        .task {
            guard (try? await Task.sleep(for: .seconds(8))) != nil else { return }
            withAnimation(Theme.Spring.snappy) { takesLong = true }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
    }

    private func card(words: Bool) -> some View {
        HStack(spacing: Theme.ui(14)) {
            DotMark(size: Theme.ui(40), form: form, label: title)
            if words {
                VStack(alignment: .leading, spacing: Theme.ui(2)) {
                    Text(title).font(.system(size: Theme.ui(14), weight: .semibold)).contentTransition(.interpolate)
                    if form == .connecting {
                        Text(takesLong && takesKeys ? "What you type isn't sent. Any key tries again now." : "What you type isn't sent.")
                            .foregroundStyle(.secondary).contentTransition(.interpolate)
                        if takesLong, let error { Text(error).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail).frame(maxWidth: Theme.ui(360), alignment: .leading) }
                    }
                }
                .font(.system(size: Theme.ui(12)))
                .fixedSize()
            }
        }
        .padding(.leading, Theme.ui(14)).padding(.trailing, Theme.ui(words ? 20 : 14)).padding(.vertical, Theme.ui(12))
        .glassPanel()
    }
}
