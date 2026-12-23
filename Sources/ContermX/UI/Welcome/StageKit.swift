import SwiftUI

/// The welcome's motion. Springs, so a page change can be turned round in
/// the middle.
enum StageMotion {
    static let travel = Animation.spring(response: 0.7, dampingFraction: 0.84)
    static let arrive = Animation.spring(response: 0.6, dampingFraction: 0.82)
    static let quick = Animation.spring(response: 0.35, dampingFraction: 0.78)
static let sweep = Animation.timingCurve(0.4, 0, 0.25, 1, duration: 1.0)
}

/// Comes out of a blur as its page arrives, one line after another, from the
/// side the page comes from. The page as a whole leaves (`PageOut`).
struct LineIn: ViewModifier {
    let order: Int
    let isForward: Bool
    @Environment(\.isStageStill) private var still
    @Environment(\.isStageSettled) private var isSettled
    @State private var hasArrived = false
    private var isIn: Bool { hasArrived || isSettled }

    func body(content: Content) -> some View {
        content
            .blur(radius: isIn || still ? 0 : 16)
            .offset(x: isIn || still ? 0 : isForward ? 36 : -36)
            .opacity(isIn ? 1 : 0)
            .onAppear { withAnimation(StageMotion.arrive.delay(0.16 + Double(order) * 0.08)) { hasArrived = true } }
    }
}

struct PageOut: Transition {
    let isForward, still: Bool

    func body(content: Content, phase: TransitionPhase) -> some View {
        let isGone = phase == .didDisappear
        content
            .blur(radius: isGone && !still ? 12 : 0)
            .offset(x: isGone && !still ? (isForward ? -40 : 40) : 0)
            .opacity(isGone ? 0 : 1)
    }
}

extension EnvironmentValues {
    /// The scene as it stands, with no entrances: for the copy in the old
    /// colors that a sweep takes away.
    @Entry var isStageSettled = false
    /// Reduce Motion: no travel, blur or loops; only fades.
    @Entry var isStageStill = false
}

/// Shows what lies on one side of a slanted front crossing from the leading
/// edge.
struct SlantWipe: ViewModifier, @preconcurrency Animatable {
    var progress: CGFloat
    var soft: CGFloat = 0.12
    var from = SweepEdge.from, to = SweepEdge.to
    /// What the front has yet to reach, instead of what it has passed.
    var isAhead = false
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let front = progress * (1 + soft)
        content.mask {
            LinearGradient(stops: [.init(color: isAhead ? .clear : .black, location: min(max(front - soft, 0), 1)),
                                   .init(color: isAhead ? .black : .clear, location: min(max(front, 0.0001), 1))],
                           startPoint: from, endPoint: to)
                .ignoresSafeArea()
        }
    }
}

/// The line of light that rides on a sweep's front.
struct SweepEdge: View, @preconcurrency Animatable {
    static let from = UnitPoint(x: 0, y: 0.25), to = UnitPoint(x: 1, y: 0.75), soft: CGFloat = 0.015

    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let at = progress * (1 + Self.soft) - Self.soft / 2
        ZStack {
            band(at, 0.10, 0.35)
            band(at, 0.012, 1)
        }
        .opacity(progress > 0 && progress < 1 ? 1 : 0)
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }

    private func band(_ at: CGFloat, _ half: CGFloat, _ strength: Double) -> some View {
        LinearGradient(stops: [.init(color: .white.opacity(0), location: at - half), .init(color: .white.opacity(strength), location: at),
                               .init(color: .white.opacity(0), location: at + half)], startPoint: Self.from, endPoint: Self.to)
    }
}

extension View {
    /// Glass with an edge that holds on a dark ground too.
    func stageGlass<S: InsettableShape>(in shape: S = Capsule(style: .continuous)) -> some View {
        glassBubble(in: shape).overlay(shape.strokeBorder(.primary.opacity(0.16), lineWidth: 1).allowsHitTesting(false))
    }
}

/// A capsule: white on dark and black on light for the main one, clear glass
/// for the rest.
struct StageButtonStyle: ButtonStyle {
    var isMain = false
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        let label = configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(isMain ? (scheme == .dark ? Color.black : .white) : .primary)
            .padding(.horizontal, isMain ? 26 : 18)
            .frame(height: 44)
            .contentShape(Capsule())
        Group {
            if isMain {
                label.background(scheme == .dark ? Color.white : .black, in: Capsule())
                    .shadow(color: .black.opacity(0.25), radius: hovering ? 16 : 8, y: hovering ? 8 : 4)
            } else {
                label.background(.primary.opacity(hovering ? 0.08 : 0), in: Capsule()).stageGlass()
            }
        }
        .scaleEffect(configuration.isPressed ? 0.94 : hovering ? 1.03 : 1)
        .animation(StageMotion.quick, value: configuration.isPressed)
        .animation(StageMotion.quick, value: hovering)
        .onHover { hovering = $0 }
    }
}

/// Choices side by side in one pill of glass; the mark slides between them.
struct StagePicker<Value: Hashable>: View {
    let label: String
    let options: [(Value, String)]
    @Binding var selection: Value?
    @Namespace private var space
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.0) { value, title in
                let on = value == selection
                Button { withAnimation(StageMotion.quick) { selection = value } } label: {
                    Text(title)
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(on ? (scheme == .dark ? Color.black : .white) : .primary)
                        .padding(.horizontal, 18)
                        .frame(height: 36)
                        .background {
                            if on {
                                Capsule().fill(scheme == .dark ? Color.white : .black)
                                    .matchedGeometryEffect(id: "mark", in: space)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .stageGlass()
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(label)
    }
}

/// Settings rows on one card of glass.
struct StageCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) { content }
            .labeledContentStyle(StageRow())
            .toggleStyle(StageSwitch())
            .buttonStyle(StageButtonStyle())
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .stageGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

private struct StageRow: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            StageLabel(label: configuration.label)
            configuration.content
        }
    }
}

private struct StageSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .top, spacing: 14) {
            StageLabel(label: configuration.label).accessibilityHidden(true)
            Spacer(minLength: 0)
            Toggle(isOn: configuration.$isOn) { configuration.label }
                .labelsHidden().toggleStyle(.switch).tint(.primary.opacity(0.55))
        }
    }
}

/// The first text is the row's name, the rest a smaller sentence about it.
private struct StageLabel<Label: View>: View {
    let label: Label

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if #available(macOS 15, *) {
                Group(subviews: label) { parts in
                    parts.first?.font(.system(size: 15, weight: .semibold))
                    ForEach(parts.dropFirst()) {
                        $0.font(.system(size: 13)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else {
                label.font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
