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
    /// Those that come while one is read.
    private var next: [News.Word] = []
    private var reader: Task<Void, Never>?

    nonisolated static let flight = 0.5

    /// How long it stays to be read, in seconds: two to notice it, and one for
    /// every fifteen characters. A question is to be thought about as well.
    /// While others wait it makes way sooner.
    nonisolated static func rest(_ word: News.Word, othersWait: Bool = false) -> Double {
        let asks = word.tone == .asks, whole = min(max(2 + Double(word.title.count + word.more.count) / 15, 4), 9) + (asks ? 3 : 0)
        return othersWait ? min(whole, asks ? 5 : 3) : whole
    }
    /// Which of those that wait is next: a question, or else the first.
    nonisolated static func first(of words: [News.Word]) -> Int { words.firstIndex { $0.tone == .asks } ?? 0 }

    func show(_ word: News.Word, in state: AppState) {
        // Any more would still be told long after they happened. Their places
        // light up without it.
        guard next.count < 3 else { return News.shared.arrived(word) }
        next.append(word)
        guard reader == nil else { return }
        reader = Task {
            while !next.isEmpty { await read(next.remove(at: Self.first(of: next)), state) }
            reader = nil
        }
    }

    private func read(_ word: News.Word, _ state: AppState) async {
        guard holds(word) else { return end(word) }
        signals.append(.init(word: word))
        var shown = 0.0, waited = 0.0
        let turn = 0.1
        while signals.contains(where: { $0.id == word.id }), holds(word), state.ownWindow != nil {
            let rest = Self.rest(word, othersWait: !next.isEmpty)
            if shown >= rest { break }
            try? await Task.sleep(for: .seconds(turn))
            // A view that goes away under the pointer doesn't always say so.
            if held == word.id, waited < 60 { waited += turn; shown = min(shown, rest - 1) } else { shown += turn }
        }
        off(word.id, state)
    }
    /// Its pane isn't looked at yet, and nobody has answered it elsewhere.
    private func holds(_ word: News.Word) -> Bool {
        guard let pane = word.place?.pane else { return true }
        return News.shared.unseen[pane]?.id == word.id && !News.shared.isOnShow(pane)
    }

    private func off(_ id: UUID, _ state: AppState) {
        guard let i = signals.firstIndex(where: { $0.id == id }), signals[i].way == .rests else { return }
        let word = signals[i].word, still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let target = still || !holds(word) ? nil : state.way(to: word.place)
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
        // Below the pill, which says what goes on in the pane.
        let from = CGPoint(x: area.midX, y: area.minY + CGFloat(Glass.paneTop) + Theme.ui(30)), color = word.tone.color(scheme)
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
            capsule(flies: flies)
                .modifier(Swoop(from: from, to: to, flies: flies))
        }
        .allowsHitTesting(signal.way == .rests)
    }

    private func capsule(flies: Bool) -> some View {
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
                .modifier(NewsGlow(word: word, hasTone: true, isCalm: word.tone == .asks && !state.prefs.blinkOnAttention))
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
                if !word.more.isEmpty { Text(word.more).font(.system(size: Theme.ui(11))).foregroundStyle(.secondary) }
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

/// A dim light that wanders behind what leads to a pane with news, until that is
/// looked at, and behind the words that say so.
struct NewsGlow: ViewModifier {
    let word: News.Word?
    /// Nil is a capsule.
    var corner: CGFloat?
    /// The bubbles of the bar have no colour of their own.
    var hasTone: Bool?
    /// Lies evenly and doesn't move.
    var isCalm = false
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        content.modifier(DimLight(cause: word?.id, color: (hasTone ?? (corner != nil) ? word?.tone ?? .done : .done).color(scheme), corner: corner,
                                  strength: word?.tone == .asks ? 0.6 : 0.42, isCalm: isCalm))
    }
}

/// The light itself, for as long as there is a cause.
struct DimLight<Cause: Equatable>: ViewModifier {
    /// Another one makes it flare up again.
    let cause: Cause?
    let color: Color
    /// Nil is a capsule.
    var corner: CGFloat?
    var strength: Float = 0.6
    /// Lies evenly and doesn't move.
    var isCalm = false
    /// It flares up as it appears, too, not only when it changes.
    var comesBright = false
    @Environment(\.accessibilityReduceMotion) private var still
    @Environment(\.controlActiveState) private var active
    /// It comes brighter than it stays.
    @State private var flare = 0.0

    func body(content: Content) -> some View {
        content
            .background {
                if cause != nil {
                    DriftingLight(color: NSColor(color), corner: corner, strength: strength, moves: !still && !isCalm && active == .key)
                        .opacity(0.75 + 0.25 * flare)
                        .scaleEffect(1 + 0.08 * flare)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.4), value: cause)
            .onChange(of: cause, initial: comesBright) { _, cause in
                guard cause != nil, !still else { return }
                flare = 1
                withAnimation(.easeOut(duration: 1.2)) { flare = 0 }
            }
    }
}

/// That of a tab. Nil for `corner` is a capsule.
struct TabNews: ViewModifier {
    @ObservedObject var tree: PaneTree
    var corner: CGFloat?
    @ObservedObject private var news = News.shared

    init(_ tree: PaneTree, corner: CGFloat? = nil) { (self.tree, self.corner) = (tree, corner) }

    func body(content: Content) -> some View {
        let word = news.unseen.isEmpty ? nil : news.word(of: tree.root.leaves().map(\.id).filter { !news.arriving.contains($0) })
        content.modifier(NewsGlow(word: word, corner: corner))
    }
}

/// That of the tabs folded away in a group.
struct FoldedNews: ViewModifier {
    let tabs: [Tab]
    let corner: CGFloat
    @ObservedObject private var news = News.shared

    func body(content: Content) -> some View {
        content.modifier(NewsGlow(word: news.unseen.isEmpty ? nil : news.word(of: tabs.flatMap { $0.paneTree.root.leaves().map(\.id) }), corner: corner))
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
