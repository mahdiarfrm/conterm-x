import SwiftUI

/// The way of a word to its place. Said in a few words at the top of the window,
/// it flies to the tab, the session or the switcher that leads to its pane, so
/// that the eye is taken to where the sound came from.
@MainActor
final class SignalModel: ObservableObject {
    enum Way: Equatable { case rests, flies(CGRect), fades }
    struct Signal: Identifiable, Equatable {
        let word: News.Word
        var way = Way.rests
        var id: UUID { word.id }
    }
    /// What a word can fly to besides a tab. Both layouts have a bell, and keep
    /// it while the other is in use.
    enum Spot: Hashable { case switcher, session(String), question(UUID), bell(sidebar: Bool) }

    @Published private(set) var signals: [Signal] = []
    var spots: [Spot: (owner: UUID, at: CGRect)] = [:]
    /// The one under the pointer waits.
    var held: UUID?

    nonisolated static let rest = 1.4, flight = 0.5

    func show(_ word: News.Word, in state: AppState) {
        // One is read at a time. The one before is on its way already.
        for s in signals { off(s.id, state) }
        guard signals.count < 4 else { return News.shared.arrived(word) }
        signals.append(.init(word: word))
        Task {
            // A view that goes away under the pointer doesn't always say so.
            var turns = 0
            repeat { try? await Task.sleep(for: .seconds(Self.rest)); turns += 1 } while held == word.id && turns < 20 && state.ownWindow != nil
            off(word.id, state)
        }
    }

    private func off(_ id: UUID, _ state: AppState) {
        guard let i = signals.firstIndex(where: { $0.id == id }), signals[i].way == .rests else { return }
        let word = signals[i].word, still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let target = still ? nil : state.way(to: word.place)
        signals[i].way = target.map(Way.flies) ?? .fades
        Task {
            try? await Task.sleep(for: .seconds(target == nil ? 0.25 : Self.flight))
            end(word)
        }
    }

    func go(to word: News.Word, _ state: AppState) {
        end(word)
        if let place = word.place { (NSApp.delegate as? AppDelegate)?.show(place, instead: state) } else { state.notificationsOpen = true }
    }

    private func end(_ word: News.Word) {
        signals.removeAll { $0.id == word.id }
        if held == word.id { held = nil }
        News.shared.arrived(word)
    }
}

extension AppState {
    /// Where this window leads to the pane: its tab, its session in the sidebar
    /// or the switcher. The bell has what has no pane.
    func way(to place: PanePlace?) -> CGRect? {
        // The window of a single tab leads nowhere else.
        guard home == nil, let window = ownWindow else { return nil }
        let inSidebar = prefs.tabOrientation != .horizontal, height = window.frame.height
        // Out of sight, it comes from this edge.
        if inSidebar, prefs.autoHideSidebar { return CGRect(x: 0, y: height / 2 - 20, width: 8, height: 40) }
        if let place {
            if inSidebar, let r = signals.spots[.question(place.pane)]?.at, r.minY > 0, r.maxY < height { return r }
            if let tab = tabs.first(where: { $0.paneTree.root.findLeaf(of: place.pane) != nil }) {
                if let r = placeInList(of: tab) {
                    return CGRect(x: r.minX - window.frame.minX, y: window.frame.maxY - r.maxY, width: r.width, height: r.height)
                }
            } else if !inSidebar { if let r = signals.spots[.switcher] { return r.at } }
            else if let r = place.session.flatMap({ signals.spots[.session($0)] })?.at {
                // Scrolled away, it is that way.
                return CGRect(x: r.minX, y: min(max(r.minY, 60), height - 60 - r.height), width: r.width, height: r.height)
            }
        }
        return signals.spots[.bell(sidebar: inSidebar)]?.at
    }
}

extension View {
    /// A word can fly here.
    func signalSpot(_ spot: SignalModel.Spot) -> some View { modifier(SignalSpot(spot: spot)) }
}

private struct SignalSpot: ViewModifier {
    let spot: SignalModel.Spot
    @EnvironmentObject private var state: AppState
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { state.signals.spots[spot] = (id, $0) }
            // Its successor may be there before it is gone.
            .onDisappear { if state.signals.spots[spot]?.owner == id { state.signals.spots[spot] = nil } }
    }
}

// MARK: In the window

struct SignalLayer: View {
    @ObservedObject var model: SignalModel
    let area: () -> CGRect

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(model.signals) { SignalCapsule(signal: $0, area: area(), model: model) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Says it, then draws together into a bead that flies off with a short tail.
private struct SignalCapsule: View {
    let signal: SignalModel.Signal
    let area: CGRect
    let model: SignalModel
    @EnvironmentObject private var state: AppState
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.colorScheme) private var scheme
    @State private var isHere = false
    @State private var size = CGSize.zero

    private static var bead: CGFloat { Theme.ui(24) }
    private var word: News.Word { signal.word }

    var body: some View {
        let from = CGPoint(x: area.midX, y: area.minY + Theme.ui(36)), color = word.tone.color(scheme)
        let target: CGRect? = if case .flies(let r) = signal.way { r } else { nil }
        let flies = target != nil, to = target.map { CGPoint(x: $0.midX, y: $0.midY) } ?? from
        ZStack {
            if flies {
                ForEach(1..<4) { i in
                    Circle().fill(color).frame(width: Self.bead * (0.62 - 0.13 * Double(i)))
                        .modifier(Swoop(from: from, to: to, trails: Double(i) * 0.03))
                        .opacity(0.5 - 0.12 * Double(i))
                }
            }
            capsule(color, flies: flies)
                .modifier(Swoop(from: from, to: to, flies: flies))
        }
        .allowsHitTesting(signal.way == .rests)
    }

    private func capsule(_ color: Color, flies: Bool) -> some View {
        Button { model.go(to: word, state) } label: {
            words
                .fixedSize()
                .onGeometryChange(for: CGSize.self, of: \.size) { size = $0 }
                .opacity(flies ? 0 : 1)
                // Gone before the edge reaches it.
                .animation(.easeOut(duration: 0.09), value: flies)
                .frame(width: flies ? Self.bead : size == .zero ? nil : size.width, height: flies ? Self.bead : size == .zero ? nil : size.height)
                .clipShape(Capsule(style: .continuous))
                .overlay { mark(Self.bead * 0.6).opacity(flies ? 1 : 0) }
                .glassBubble()
                .overlay { Capsule(style: .continuous).strokeBorder(color.opacity(word.tone == .done ? 0.35 : 0.8), lineWidth: 1.5) }
                .shadow(color: .black.opacity(0.28), radius: 14, y: 6)
                .contentShape(Capsule())
        }
        .buttonStyle(.press)
        .onHover { model.held = $0 ? word.id : model.held == word.id ? nil : model.held }
        .help("Go to it")
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: flies)
        .opacity(isHere && signal.way != .fades ? 1 : 0)
        .scaleEffect(isHere || still ? 1 : 0.8)
        .offset(y: isHere || still ? 0 : -26)
        .animation(.easeOut(duration: 0.2), value: signal.way)
        .onAppear { withAnimation(still ? .easeOut(duration: 0.15) : .spring(response: 0.36, dampingFraction: 0.7)) { isHere = true } }
    }

    private var words: some View {
        HStack(spacing: Theme.ui(9)) {
            mark(Theme.ui(17))
            VStack(alignment: .leading, spacing: 1) {
                Text(word.title).font(.system(size: Theme.ui(12.5), weight: .semibold))
                let more = [word.about, word.whereabouts ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
                if !more.isEmpty { Text(more).font(.system(size: Theme.ui(11))).foregroundStyle(.secondary) }
            }
            .lineLimit(1)
            .frame(maxWidth: Theme.ui(330), alignment: .leading)
            .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.leading, Theme.ui(14)).padding(.trailing, Theme.ui(18)).padding(.vertical, Theme.ui(8))
    }

    @ViewBuilder private func mark(_ size: CGFloat) -> some View {
        if word.tool == .generic { Image(systemName: word.tone == .failed ? "exclamationmark" : "terminal").font(.system(size: size * 0.8, weight: .semibold)) }
        else { AgentMark(tool: word.tool, size: size) }
    }
}

/// Along a curve that dips before it rises, as a thing thrown.
private struct Swoop: ViewModifier {
    let from: CGPoint, to: CGPoint
    var flies = true
    /// How far behind.
    var trails = 0.0
    @State private var isOff = false

    func body(content: Content) -> some View {
        content.modifier(Path(at: isOff ? 1 : 0, from: from, to: to))
            .onChange(of: flies, initial: true) { _, flies in
                guard flies else { return }
                withAnimation(.timingCurve(0.45, 0, 0.25, 1, duration: SignalModel.flight - 0.03).delay(trails)) { isOff = true }
            }
    }

    private struct Path: ViewModifier, @preconcurrency Animatable {
        var at: Double
        let from: CGPoint, to: CGPoint
        var animatableData: Double { get { at } set { at = newValue } }

        func body(content: Content) -> some View { content.position(Swoop.point(at, from, to)) }
    }

    static func point(_ t: Double, _ a: CGPoint, _ b: CGPoint) -> CGPoint {
        let c = CGPoint(x: a.x + (b.x - a.x) * 0.2, y: max(a.y, b.y) + 36)
        func mix(_ a: Double, _ c: Double, _ b: Double) -> Double { (1 - t) * (1 - t) * a + 2 * (1 - t) * t * c + t * t * b }
        return CGPoint(x: mix(a.x, c.x, b.x), y: mix(a.y, c.y, b.y))
    }
}

// MARK: Where it lands

extension News.Word.Tone {
    func color(_ scheme: ColorScheme) -> Color {
        switch self {
        case .asks: Glass.attention
        case .failed: Drop.bad
        case .done: scheme == .dark ? .white : .black
        }
    }
}

/// The bar draws the glass of all its bubbles over what they are drawn on: there
/// the rim goes on the bubble's content, and the light around the bubble.
enum GlowPart { case rim, light, both }

/// A rim and its light around what leads to a pane with news, until that is
/// looked at. The light breathes while an agent asks something.
struct NewsGlow<S: InsettableShape>: ViewModifier {
    let word: News.Word?
    let shape: S
    let pulse: AttentionPulse.Layer.Shape
    let part: GlowPart
    /// The bar has no colour of its own: there it is by the light alone.
    let isPlain: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.controlActiveState) private var active
    @EnvironmentObject private var prefs: Preferences
    @State private var ring = 1.0

    func body(content: Content) -> some View {
        content
            .overlay {
                if let word {
                    let isQuiet = word.tone == .done || isPlain && word.tone != .asks
                    let color = (isPlain ? News.Word.Tone.done : word.tone).color(scheme), breathes = word.tone == .asks && prefs.blinkOnAttention && !still && active == .key
                    ZStack {
                        if part != .rim { AttentionPulse(layers: [.init(shape: pulse, color: NSColor(color), lineWidth: 1.5, glow: 7,
                                                      opacity: breathes ? 0.35...1 : isQuiet ? 0.5...0.5 : 1...1)], period: 2.4) }
                        if part != .light { shape.strokeBorder(color.opacity(isQuiet ? 0.55 : 0.95), lineWidth: 1.5) }
                        if part != .rim { shape.stroke(color, lineWidth: 2).scaleEffect(x: 1 + 0.14 * ring, y: 1 + 0.5 * ring).opacity(1 - ring) }
                    }
                    .allowsHitTesting(false)
                    .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.25), value: word?.id)
            .onChange(of: word?.id) { _, id in
                guard id != nil, !still else { return }
                ring = 0
                withAnimation(.easeOut(duration: 0.6)) { ring = 1 }
            }
    }
}

extension NewsGlow where S == Capsule {
    /// For the bubbles of the bar.
    init(_ word: News.Word?, _ part: GlowPart = .both) { self.init(word: word, shape: Capsule(style: .continuous), pulse: .capsule, part: part, isPlain: true) }
}
extension NewsGlow where S == RoundedRectangle {
    init(_ word: News.Word?, corner: CGFloat) {
        self.init(word: word, shape: RoundedRectangle(cornerRadius: corner, style: .continuous), pulse: .roundedRect(cornerRadius: corner), part: .both, isPlain: false)
    }
}

/// That of a tab. Nil for `corner` is a capsule.
struct TabNews: ViewModifier {
    @ObservedObject var tree: PaneTree
    var corner: CGFloat?
    var part: GlowPart
    @ObservedObject private var news = News.shared

    init(_ tree: PaneTree, corner: CGFloat? = nil, _ part: GlowPart = .both) { (self.tree, self.corner, self.part) = (tree, corner, part) }

    func body(content: Content) -> some View {
        let word = news.unseen.isEmpty ? nil : news.word(of: tree.root.leaves().map(\.id).filter { !news.arriving.contains($0) })
        if let corner { content.modifier(NewsGlow(word, corner: corner)) } else { content.modifier(NewsGlow(word, part)) }
    }
}

/// That of the tabs folded away in a group.
struct FoldedNews: ViewModifier {
    let tabs: [Tab]
    let corner: CGFloat
    @ObservedObject private var news = News.shared

    func body(content: Content) -> some View {
        content.modifier(NewsGlow(news.unseen.isEmpty ? nil : news.word(of: tabs.flatMap { $0.paneTree.root.leaves().map(\.id) }), corner: corner))
    }
}

/// The same for who doesn't see it. After the label of a tab or a group.
struct SaysNews: ViewModifier {
    let tabs: [Tab]
    /// What there is to say besides.
    var state: String?
    @ObservedObject private var news = News.shared

    func body(content: Content) -> some View {
        let word = news.unseen.isEmpty ? nil : news.word(of: tabs.flatMap { $0.paneTree.root.leaves().map(\.id) })
        content.accessibilityValue([state, word?.title].compactMap { $0 }.joined(separator: ", "))
    }
}

/// A list that has just moved takes no clicks for a moment: the answer under the
/// pointer may be another one than was aimed at.
struct HoldsStill: ViewModifier {
    let ids: [UUID]
    @State private var moves = false

    func body(content: Content) -> some View {
        content.allowsHitTesting(!moves)
            .onChange(of: ids) { moves = true }
            .task(id: ids) {
                try? await Task.sleep(for: .milliseconds(600))
                if !Task.isCancelled { moves = false }
            }
    }
}
