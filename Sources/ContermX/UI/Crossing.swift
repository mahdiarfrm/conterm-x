import CxCore
import IOSurface
import SwiftUI

/// The way of a window to another session. What was last seen of it fills the
/// window at once, and stays until its terminals have something to show: from
/// another machine the answer takes a few trips over the network.
@MainActor
final class CrossingModel: ObservableObject {
    struct Way: Equatable {
        let id = UUID(), since = Date()
        /// Where it goes: the machine, or the session on this one.
        let name: String
        /// Nil when nothing has been seen of it yet.
        let tab: FarTab?
        /// Where its picture is now, in the window.
        let from: CGRect
        /// The terminal's own, for the picture to pass into it unnoticed.
        let ground: Color?
        static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    }

    @Published private(set) var way: Way?

    /// Whether the picture has come to rest, and may give way to the terminals.
    var hasLanded: Bool { way.map { $0.since.timeIntervalSinceNow < -Self.travel } ?? true }
    static let travel = 0.3

    func start(to name: String, _ tab: FarTab? = nil, from: CGRect = .zero, in state: AppState) {
        let pane = state.selectedTab?.paneTree.activePane, painter = (pane?.content as? EditorHost)?.view.painter
        let ground = painter.map { Color(cgColor: $0.color($0.background)) } ?? TerminalPicture.surface(of: pane?.controller?.view?.layer).flatMap(Self.corner)
        way = Way(name: name, tab: tab, from: from, ground: ground)
        NSApp.keyWindow?.makeFirstResponder(nil)
    }

    /// The colour in the corner of a terminal's picture, where no text is.
    private static func corner(_ s: IOSurfaceRef) -> Color? {
        guard IOSurfaceGetPixelFormat(s) == 0x4247_5241 /* BGRA */, IOSurfaceGetWidth(s) > 4, IOSurfaceGetHeight(s) > 4,
              IOSurfaceLock(s, .readOnly, nil) == 0 else { return nil }
        defer { IOSurfaceUnlock(s, .readOnly, nil) }
        let p = IOSurfaceGetBaseAddress(s).advanced(by: 2 * IOSurfaceGetBytesPerRow(s) + 8).assumingMemoryBound(to: UInt8.self)
        // As clear as the terminal is, for the window to show through alike. Its
        // colours are multiplied by that already.
        let alpha = Double(p[3]) / 255
        guard alpha > 0 else { return .clear }
        func part(_ i: Int) -> Double { min(1, Double(p[i]) / 255 / alpha) }
        return Color(.displayP3, red: part(2), green: part(1), blue: part(0), opacity: alpha)
    }

    /// It didn't come, or is no longer wanted: back to what the window shows.
    func stop(_ state: AppState) {
        guard way != nil else { return }
        way = nil
        state.focusActiveSurface()
    }

    func cancel(_ state: AppState) {
        state.trip += 1
        stop(state)
    }
}

struct CrossingPresenter: View {
    @ObservedObject var model: CrossingModel
    let area: () -> CGRect

    var body: some View {
        ZStack {
            if let way = model.way {
                Crossing(way: way, area: area()).id(way.id).transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.18), value: model.way)
    }
}

/// What the window had, out of sight while the picture of another session lies
/// over its terminals.
struct FadesForCrossing: ViewModifier {
    @ObservedObject var model: CrossingModel
    func body(content: Content) -> some View {
        content.opacity(model.way == nil ? 1 : 0)
            .animation(.easeOut(duration: 0.22), value: model.way == nil)
    }
}

/// A session that ends falls away, and the one used before it comes forward from
/// behind.
struct Stands: ViewModifier {
    let stand: AppState.Stand
    @Environment(\.accessibilityReduceMotion) private var still

    func body(content: Content) -> some View {
        content
            .scaleEffect(still || stand == .here ? 1 : stand == .fallen ? 0.9 : 0.955)
            .offset(y: still || stand != .fallen ? 0 : 56)
            // Out of sight it takes its place at once.
            .animation(stand == .behind ? nil : .spring(response: 0.46, dampingFraction: 0.84), value: stand)
            // The other one's ground is clear, and two texts would be read at once.
            .opacity(stand == .behind ? 0 : 1)
            .animation(stand == .behind ? nil : .easeIn(duration: 0.24), value: stand)
    }
}

private struct Crossing: View {
    let way: CrossingModel.Way
    let area: CGRect
    @ObservedObject private var elsewhere = Elsewhere.shared
    @EnvironmentObject private var fonts: FontCatalog
    @EnvironmentObject private var state: AppState
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var isThere = false
    /// Out of focus once it has come to rest: what it shows is not live yet. The
    /// terminals come into focus in its place, and no line is seen twice.
    @State private var isWaiting = false
    @State private var takesLong = false
    @State private var light = false

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Glass.paneCorner, style: .continuous) }
    private var grows: Bool { !still && way.from.width > 0 && area.width > 0 }

    var body: some View {
        ZStack(alignment: .topLeading) {
            picture
                .frame(width: area.width, height: area.height)
                .overlay { if !still { sweep } }
                .clipShape(shape)
                .shadow(color: .black.opacity(isThere ? 0 : 0.35), radius: 24, y: 10)
                .scaleEffect(isThere || !grows ? 1 : way.from.width / area.width)
                .offset(x: isThere || !grows ? 0 : way.from.midX - area.midX, y: isThere || !grows ? 0 : way.from.midY - area.midY)
                .offset(x: area.minX, y: area.minY)
            if takesLong {
                label
                    .frame(width: area.width, height: area.height, alignment: .bottom)
                    .offset(x: area.minX, y: area.minY - 28)
                    .transition(still ? .opacity : .offset(y: 14).combined(with: .opacity))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .contentShape(Rectangle())
        .onAppear {
            withAnimation(still ? .easeOut(duration: 0.15) : .spring(response: 0.36, dampingFraction: 0.88)) { isThere = true }
            withAnimation(.easeInOut(duration: 0.3).delay(still ? 0 : 0.12)) { isWaiting = true }
        }
        .task {
            // Said only when there is time to read it.
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            withAnimation(Theme.Spring.snappy) { takesLong = true }
            light = true
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Going to \(way.name)")
    }

    @ViewBuilder private var picture: some View {
        if let tab = way.tab {
            FarScreens(tab: tab, texts: elsewhere.texts, theme: elsewhere.theme, ground: way.ground,
                       font: (fonts.currentFamily, fonts.currentSize), gap: Glass.gap, inset: 8, top: CGFloat(Glass.paneTop) - 8, blur: isWaiting ? 5 : 0)
        } else {
            (way.ground ?? elsewhere.theme?.background ?? Color(nsColor: .textBackgroundColor)).opacity(isThere ? 0.7 : 0)
        }
    }

    /// A light that passes over it as long as nothing has come.
    private var sweep: some View {
        LinearGradient(colors: [.clear, .white.opacity(0.07), .clear], startPoint: .leading, endPoint: .trailing)
            .frame(width: area.width * 0.45)
            .rotationEffect(.degrees(14))
            .scaleEffect(y: 1.6)
            .offset(x: light ? area.width : -area.width)
            .animation(light ? .easeInOut(duration: 1.5).repeatForever(autoreverses: false) : nil, value: light)
            .allowsHitTesting(false)
    }

    private var label: some View {
        HStack(spacing: Theme.ui(8)) {
            DotMotion(.twist, size: Theme.ui(24))
            Text(way.name).foregroundStyle(.primary)
            if !state.isLeaving { Text("esc").foregroundStyle(.secondary) }
        }
        .font(.system(size: Theme.ui(12), weight: .medium))
        .padding(.horizontal, Theme.ui(14))
        .frame(height: Theme.ui(34))
        .glassPanel()
    }
}
