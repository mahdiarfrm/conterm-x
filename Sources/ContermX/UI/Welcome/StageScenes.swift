import SwiftUI

/// The text logo coming together: its glass X is wiped in out of a blur, a
/// glint crosses it, the name follows, and then the X takes its violet.
/// On the other pages the name is gone and dots stand in for the X.
struct StageMark: View {
    let height: CGFloat
    let isAway: Bool
    /// The X is here as glass, not on its way as dots.
    let hasLetter: Bool
    let light: Bool
    /// The X has landed; the light swells with it.
    let onLanding: () -> Void
    @Environment(\.isStageStill) private var still
    @Environment(\.isStageSettled) private var isSettled
    @State private var letter: CGFloat = 0
    @State private var name: CGFloat = 0
    @State private var glint: CGFloat = 0
    @State private var isSharp = false

    var body: some View {
        // The letter fills the right end of its canvas.
        let foot = UnitPoint(x: 0.70, y: 1), head = UnitPoint(x: 0.99, y: 0)
        ZStack {
            GlassLetter(isSharp: isSharp, staysLit: true)
                .overlay {
                    Color.white.opacity(0.9)
                        .mask(Image(nsImage: GlassLetter.onDark).resizable())
                        .mask {
                            LinearGradient(stops: [.init(color: .clear, location: max(glint - 0.16, 0)), .init(color: .black, location: min(max(glint, 0.001), 1)),
                                                   .init(color: .clear, location: min(max(glint + 0.1, 0.002), 1))],
                                           startPoint: foot, endPoint: head)
                        }
                        .opacity(glint > 0 && glint < 1 ? 1 : 0)
                }
                .modifier(SlantWipe(progress: letter, soft: 0.5, from: foot, to: head))
                .scaleEffect(1.35 - 0.35 * letter, anchor: UnitPoint(x: 0.84, y: 0.5))
                .blur(radius: height * 0.12 * (1 - letter))
                .opacity(hasLetter ? 1 : 0)
                // Gone at once: the dots are already leaving.
                .animation(.easeOut(duration: hasLetter ? 0.3 : 0.1), value: hasLetter)
            Image(nsImage: WelcomeWordmark.image)
                .resizable().interpolation(.high).renderingMode(.template)
                .foregroundStyle(WelcomeColor.wordmark(light))
                .modifier(SlantWipe(progress: name, soft: 0.3, from: UnitPoint(x: 0, y: 0.5), to: UnitPoint(x: 0.75, y: 0.5)))
                .blur(radius: height * 0.07 * (1 - name))
                .offset(x: height * 0.14 * (1 - name))
                .blur(radius: isAway ? 10 : 0)
                .opacity(isAway ? 0 : 1)
        }
        .frame(width: height * WelcomeWordmark.aspect, height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Conterm X")
        .accessibilityAddTraits(.isHeader)
        .task { await assemble() }
    }

    private func assemble() async {
        if isSettled || still {
            withAnimation(isSettled ? nil : .easeOut(duration: 0.3)) { letter = 1; name = 1 }
            isSharp = true
            onLanding()
            return
        }
        do {
            try await Task.sleep(for: .milliseconds(350))
            withAnimation(.timingCurve(0.3, 0, 0.1, 1, duration: 1.0)) { letter = 1 }
            try await Task.sleep(for: .milliseconds(620))
            onLanding()
            withAnimation(.easeInOut(duration: 0.8)) { glint = 1 }
            withAnimation(.timingCurve(0.2, 0.6, 0.2, 1, duration: 0.95)) { name = 1 }
            try await Task.sleep(for: .milliseconds(850))
            isSharp = true
        } catch {
            // Moved on before it was done.
            withAnimation(StageMotion.quick) { letter = 1; name = 1 }
            isSharp = true
        }
    }
}

/// This Mac's other machines around it: dim and apart, then joined by lines
/// that draw out from the middle, each lighting up as its line arrives.
struct StageDevices: View {
    let isConnected: Bool
    let size: CGSize
    /// This Mac's terminal, in the middle.
    let center: CGSize
    @Environment(\.isStageStill) private var still
    @State private var reach: CGFloat = 0

    /// Where the machines are, for a scene of `size`.
    static func places(in size: CGSize) -> [CGPoint] { Joined.places(in: size) }

    var body: some View {
        Joined(reach: reach, size: size, center: center)
            .onChange(of: isConnected, initial: true) { _, on in
                withAnimation(still ? nil : on ? .easeInOut(duration: 2).delay(0.6) : StageMotion.travel) { reach = on ? 1 : 0 }
            }
    }
}

private struct Joined: View, @preconcurrency Animatable {
    var reach: CGFloat
    let size, center: CGSize
    var animatableData: CGFloat {
        get { reach }
        set { reach = newValue }
    }

    private static let machines: [(symbol: String, x: CGFloat, y: CGFloat)] = [
        ("laptopcomputer", -0.40, -0.30), ("iphone", 0.02, -0.42), ("desktopcomputer", 0.40, -0.26),
        ("server.rack", 0.42, 0.24), ("ipad", 0.04, 0.40), ("server.rack", -0.40, 0.28),
    ]

    var body: some View {
        ZStack {
            ForEach(Self.machines.indices, id: \.self) { i in
                let at = place(i)
                Path { $0.move(to: edge(toward: at)); $0.addLine(to: at) }
                    .trim(from: 0, to: part(i))
                    .stroke(.primary.opacity(0.55), style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
            }
            GlassGroup(spacing: 0) {
                ZStack {
                    ForEach(Self.machines.indices, id: \.self) { i in
                        let lit = part(i) > 0.95, shape = RoundedRectangle(cornerRadius: 24, style: .continuous)
                        Image(systemName: Self.machines[i].symbol)
                            .font(.system(size: 28))
                            .foregroundStyle(.primary.opacity(lit ? 1 : 0.5))
                            .scaleEffect(lit ? 1 : 0.86)
                            .frame(width: 78, height: 78)
                            .background(.primary.opacity(lit ? 0.18 : 0), in: shape)
                            .stageGlass(in: shape)
                            .animation(StageMotion.quick, value: lit)
                            .position(place(i))
                    }
                }
            }
        }
        .frame(width: size.width, height: size.height)
        .accessibilityHidden(true)
    }

    static func places(in size: CGSize) -> [CGPoint] {
        machines.map { CGPoint(x: size.width * (0.5 + $0.x), y: size.height * (0.5 + $0.y)) }
    }

    private func place(_ i: Int) -> CGPoint { Self.places(in: size)[i] }

    /// Where a line to `at` leaves the terminal, which is clear enough to show
    /// anything drawn behind it.
    private func edge(toward at: CGPoint) -> CGPoint {
        let mid = CGPoint(x: size.width / 2, y: size.height / 2), dx = at.x - mid.x, dy = at.y - mid.y
        let share = min(center.width / 2 / max(abs(dx), 1), center.height / 2 / max(abs(dy), 1), 1)
        return CGPoint(x: mid.x + dx * share, y: mid.y + dy * share)
    }

    /// One line after another.
    private func part(_ i: Int) -> CGFloat {
        min(max(reach * CGFloat(Self.machines.count + 2) / 3 - CGFloat(i) / 3, 0), 1)
    }
}

/// Three shortcuts as big keys that press themselves in turn.
struct StageKeys: View {
    @Environment(\.isStageStill) private var still
    @State private var pressed: Int?

    private static let keys = [("K", "⌘", "Find anything"), ("D", "⌘", "Split the terminal"), ("A", "⇧⌘", "See your agents")]

    var body: some View {
        HStack(spacing: 36) {
            ForEach(Self.keys.indices, id: \.self) { i in
                let (key, held, what) = Self.keys[i], isDown = pressed == i
                VStack(spacing: 20) {
                    let shape = RoundedRectangle(cornerRadius: 38, style: .continuous)
                    Text(key)
                        .font(.system(size: 64, weight: .medium, design: .rounded))
                        .frame(width: 164, height: 164)
                        .overlay(alignment: .topLeading) {
                            Text(held).font(.system(size: 20, weight: .medium)).foregroundStyle(.secondary).padding(18)
                        }
                        .background(.primary.opacity(isDown ? 0.22 : 0.04), in: shape)
                        .stageGlass(in: shape)
                        .scaleEffect(isDown ? 0.92 : 1)
                        .offset(y: isDown ? 7 : 0)
                        .shadow(color: .black.opacity(isDown ? 0.15 : 0.35), radius: isDown ? 6 : 26, y: isDown ? 3 : 18)
                    Text(what).font(.system(size: 15, weight: .medium)).foregroundStyle(.primary.opacity(isDown ? 1 : 0.9))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(what): \(held)\(key)")
            }
        }
        .task {
            guard !still else { return }
            try? await Task.sleep(for: .seconds(1.1))
            // Twice through, then at rest.
            for i in 0..<Self.keys.count * 2 {
                guard !Task.isCancelled else { return }
                withAnimation(.spring(response: 0.18, dampingFraction: 0.8)) { pressed = i % 3 }
                try? await Task.sleep(for: .milliseconds(260))
                withAnimation(.spring(response: 0.45, dampingFraction: 0.55)) { pressed = nil }
                try? await Task.sleep(for: .milliseconds(i % 3 == 2 ? 1400 : 520))
            }
        }
    }
}
