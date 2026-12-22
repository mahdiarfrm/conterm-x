import SwiftUI

/// The content language for panels of glass (`glassPanel`).
///
/// Everything is inset by `Drop.inset` and grouped by space and faint fills
/// rather than rules. Type is the system's; colour appears only where it
/// says something about state.
enum Drop {
    /// Content inset from the panel's edge.
    static let inset: CGFloat = 20
    static let sectionGap: CGFloat = 20
    /// Concentric with the panel's corner, a little in from its edge.
    static let wellRadius: CGFloat = 14

    // Deeper on light glass, where the pale tones lose their contrast.
    static let good = Theme.dynamic(light: NSColor(srgbRed: 0.05, green: 0.47, blue: 0.22, alpha: 1),
                                    dark: NSColor(srgbRed: 0.46, green: 0.90, blue: 0.62, alpha: 1))
    static let bad  = Theme.dynamic(light: NSColor(srgbRed: 0.77, green: 0.13, blue: 0.15, alpha: 1),
                                    dark: NSColor(srgbRed: 1.00, green: 0.50, blue: 0.50, alpha: 1))
    static let warn = Theme.dynamic(light: NSColor(srgbRed: 0.66, green: 0.35, blue: 0.00, alpha: 1),
                                    dark: NSColor(srgbRed: 1.00, green: 0.76, blue: 0.42, alpha: 1))

    /// The ink of a mark or a filled track.
    static let sheen = Color.primary.opacity(0.8)

    static func display(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font {
        .system(size: size, weight: weight)
    }

    static func title(_ size: CGFloat = 17) -> Font {
        .system(size: size, weight: .semibold)
    }

    static func mono(_ size: CGFloat, _ weight: Font.Weight = .regular) -> Font {
        .system(size: size, weight: weight, design: .monospaced)
    }
}

// MARK: - Lens

/// Window chrome as a drop, drawn in SwiftUI for surfaces too small or too
/// many for system glass each: tabs, sidebar cards, toolbar pills. At
/// rest it is a clear body under a rim lit from the top-leading corner.
/// `lit` — the selected or focused one — adds the rest of a drop's optics:
/// light gathered along the far edge, wet light inside the near rim, and a
/// rim that splits warm where light enters and cool where it leaves.
/// `bed` darkens the glass under text that must stay readable over the
/// window's own backdrop. A card-sized lens sets `gathers` false: gathered
/// and wet light are a small drop's optics, and across a card they read as
/// a stray inner frame, so a lit card keeps only its body and rim.
struct DropLens<S: InsettableShape>: View {
    let shape: S
    var lit = false
    var light = false
    var tint: Color? = nil
    var bed: Double = 0
    var gathers = true

    var body: some View {
        let ink = Theme.textPrimary
        ZStack {
            if bed > 0 {
                shape.fill(light ? Color.white.opacity(bed) : Color.black.opacity(bed))
            }
            shape.fill(LinearGradient(colors: bodyColors, startPoint: .top, endPoint: .bottom))
            if let tint { shape.fill(tint.opacity(0.05)) }
            if lit, gathers {
                // Light gathered at the far edge.
                shape.stroke(Color.white.opacity(light ? 0.55 : 0.44), lineWidth: 3)
                    .blur(radius: 2.5)
                    .mask(shape.fill(LinearGradient(colors: [.clear, .clear, .black],
                                                    startPoint: .top, endPoint: .bottom)))
                // Wet light just inside the top-leading rim. A stroke of the
                // lens's own outline, so it bends with the corner at any size.
                shape.inset(by: 1.5)
                    .stroke(Color.white.opacity(light ? 0.80 : 0.50), lineWidth: 1.2)
                    .blur(radius: 0.9)
                    .mask(shape.fill(LinearGradient(
                        stops: [.init(color: .black, location: 0),
                                .init(color: .clear, location: 0.38)],
                        startPoint: .topLeading, endPoint: .bottomTrailing)))
            }
            if lit {
                // Dispersion along the rim.
                shape.strokeBorder(
                    LinearGradient(stops: [
                        .init(color: Color(red: 1.00, green: 0.62, blue: 0.40), location: 0),
                        .init(color: .clear, location: 0.34),
                        .init(color: .clear, location: 0.66),
                        .init(color: Color(red: 0.42, green: 0.74, blue: 1.00), location: 1),
                    ], startPoint: .topLeading, endPoint: .bottomTrailing),
                    lineWidth: 2)
                    .blur(radius: 1.4)
                    .opacity(light ? 0.35 : 0.60)
                    .blendMode(.plusLighter)
            }
            shape.strokeBorder(
                LinearGradient(stops: [
                    .init(color: ink.opacity(lit ? 0.62 : 0.30), location: 0),
                    .init(color: ink.opacity(lit ? 0.08 : 0.05), location: 0.40),
                    .init(color: ink.opacity(lit ? 0.08 : 0.05), location: 0.70),
                    .init(color: ink.opacity(lit ? 0.32 : 0.14), location: 1),
                ], startPoint: .topLeading, endPoint: .bottomTrailing),
                lineWidth: 0.75)
        }
        .allowsHitTesting(false)
    }

    private var bodyColors: [Color] {
        switch (light, lit && gathers) {
        case (false, false): return [Color.white.opacity(0.085), Color.white.opacity(0.03)]
        case (false, true):  return [Color.white.opacity(0.17), Color.white.opacity(0.05)]
        case (true, false):  return [Color.white.opacity(0.50), Color.white.opacity(0.34)]
        case (true, true):   return [Color.white.opacity(0.70), Color.white.opacity(0.44)]
        }
    }
}

// MARK: - Header

/// A panel's masthead: its subject, a line of context, and the controls.
struct DropHeader<Context: View, Controls: View>: View {
    let title: String
    var gem: Color? = nil
    var gemHelp: String = ""
    let onClose: () -> Void
    @ViewBuilder var context: Context
    @ViewBuilder var controls: Controls

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(title)
                        .font(Drop.title())
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let gem { DropGem(color: gem).help(gemHelp).accessibilityLabel(gemHelp) }
                }
                context
            }
            Spacer(minLength: 12)
            controls
            DropIconButton(symbol: "xmark", help: "Close (esc)", action: onClose)
        }
        .padding(.horizontal, Drop.inset)
        .padding(.top, 18)
        .padding(.bottom, 14)
    }
}

extension DropHeader where Controls == EmptyView {
    init(title: String, gem: Color? = nil, gemHelp: String = "",
         onClose: @escaping () -> Void, @ViewBuilder context: () -> Context) {
        self.init(title: title, gem: gem, gemHelp: gemHelp,
                  onClose: onClose, context: context, controls: { EmptyView() })
    }
}

/// Context line under a `DropHeader` title.
struct DropContext: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(Drop.display(12, .regular))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.middle)
    }
}

/// A small, quiet heading.
struct DropEyebrow: View {
    let text: String
    /// Shown as a dot: a status, or a group's colour.
    var tint: Color? = nil
    /// Leads with the app's mark, for the app's own pages.
    var branded = false
    init(_ text: String, tint: Color? = nil, branded: Bool = false) {
        self.text = text; self.tint = tint; self.branded = branded
    }

    var body: some View {
        HStack(spacing: 6) {
            if branded {
                ContermGlyph().fill(.secondary).frame(width: 16, height: 16)
            } else if let tint {
                DropGem(color: tint)
            }
            Text(text)
                .font(Drop.display(11))
                .foregroundStyle(.secondary)
        }
    }
}

/// Status light.
struct DropGem: View {
    let color: Color

    var body: some View {
        Circle().fill(color).frame(width: 7, height: 7)
    }
}

// MARK: - Sections

/// A titled group.
struct DropSection<Content: View>: View {
    let label: String
    var tint: Color? = nil
    var count: Int? = nil
    let order: Int
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 5) {
                DropEyebrow(label, tint: tint)
                if let count {
                    Text("\(count)")
                        .font(Drop.display(11, .regular))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A scroll view as tall as its content, up to `maxHeight`. By itself one
/// takes its whole proposed height; capping it at the measured content keeps
/// a short panel short, and leaving it free below that lets the panel give
/// way in a window too small for it.
struct DropScroll<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder var content: Content
    @State private var height: CGFloat = 0

    var body: some View {
        ScrollView {
            content.onGeometryChange(for: CGFloat.self, of: \.size.height) { height = $0 }
        }
        .scrollIndicators(.never)
        .frame(maxHeight: min(height, maxHeight))
    }
}

/// Scrolling body of a panel: sections stacked on `Drop.sectionGap`.
struct DropBody<Content: View>: View {
    var maxHeight: CGFloat = 560
    @ViewBuilder var content: Content

    var body: some View {
        DropScroll(maxHeight: maxHeight) {
            VStack(alignment: .leading, spacing: Drop.sectionGap) { content }
                .padding(.horizontal, Drop.inset)
                .padding(.bottom, Drop.inset)
        }
    }
}

/// Faint panel that groups rows.
struct DropWell<Content: View>: View {
    var padding: CGFloat = 4
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) { content }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .dropWell()
    }
}

extension View {
    /// The bed of a `DropWell`, for content that lays itself out.
    func dropWell(_ radius: CGFloat = Drop.wellRadius) -> some View {
        background(RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(Color.primary.opacity(0.05)))
    }
}

/// Row inside a `DropWell`, marked under the pointer when it does something.
struct DropRow<Content: View>: View {
    var action: (() -> Void)? = nil
    @ViewBuilder var content: Content
    @State private var hovering = false

    var body: some View {
        let row = content
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
        if let action {
            Button(action: action) {
                row
                    .glassFill(false, hovering: hovering,
                               in: RoundedRectangle(cornerRadius: Drop.wellRadius - 4, style: .continuous))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
        } else {
            row
        }
    }
}

// MARK: - Small parts

struct DropChip: View {
    let text: String
    var symbol: String? = nil
    var tint: Color = .secondary

    var body: some View {
        HStack(spacing: 4) {
            if let symbol {
                Image(systemName: symbol).font(.system(size: 9, weight: .medium))
            }
            Text(text).font(Drop.display(11, .medium)).lineLimit(1)
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(tint.opacity(0.14)))
    }
}

/// Label over value, for facts that don't earn a figure.
struct DropFact: View {
    let label: String
    let value: String
    var tint: Color = Theme.textPrimary
    var mono = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(Drop.display(11, .regular))
                .foregroundStyle(.secondary)
            Text(value)
                .font(mono ? Drop.mono(12) : Drop.display(13, .medium))
                .foregroundStyle(tint)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
        }
    }
}

/// Round control.
struct DropIconButton: View {
    let symbol: String
    var help: String = ""
    var spinning = false
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Group {
                if spinning {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(hovering ? .primary : .secondary)
                }
            }
            .frame(width: 24, height: 24)
            .background(Circle().fill(Color.primary.opacity(hovering ? 0.14 : 0.07)))
            .opacity(enabled ? 1 : 0.4)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = enabled && $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Capsule action. The prominent one is a panel's default.
struct DropButton: View {
    let title: String
    var symbol: String? = nil
    var prominent = false
    /// Colours a prominent button's body, or a plain one's label.
    var tint: Color? = nil
    /// Takes the width it is offered, for buttons that share a row.
    var fills = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let symbol {
                    Image(systemName: symbol).font(.system(size: 11, weight: .medium))
                }
                Text(title).lineLimit(1)
            }
            .frame(maxWidth: fills ? .infinity : nil)
        }
        .buttonStyle(DropButtonStyle(prominent: prominent, tint: tint))
    }
}

/// Selectable capsule for a filter row.
struct DropFilterChip: View {
    let title: String
    var count: Int? = nil
    let selected: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title).font(Drop.display(12, .medium))
                if let count {
                    Text("\(count)")
                        .font(Drop.display(11, .regular))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .foregroundStyle(selected ? .primary : .secondary)
            .padding(.horizontal, 11)
            .padding(.vertical, 5)
            .glassFill(selected, hovering: hovering && enabled)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .opacity(enabled ? 1 : 0.4)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// MARK: - States

/// Quiet full-width statement for an empty or settled state.
struct DropStatement: View {
    let symbol: String
    let title: String
    var message: String? = nil

    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 24, weight: .regular))
                .foregroundStyle(.secondary)
                .padding(.bottom, 4)
            Text(title)
                .font(Drop.display(13))
            if let message {
                Text(message)
                    .font(Drop.display(12, .regular))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 360)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Drop.inset)
        .padding(.top, 20)
        .padding(.bottom, 36)
    }
}

// MARK: - Controls

/// The system's switch.
struct DropToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Toggle(configuration).toggleStyle(.switch).controlSize(.small)
    }
}

extension ToggleStyle where Self == DropToggleStyle {
    static var drop: DropToggleStyle { DropToggleStyle() }
}


/// One of a few values, as a row of filter chips: the drop's segmented
/// control.
struct DropChoice<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [(value: Value, title: String)]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(options, id: \.value) { option in
                DropFilterChip(title: option.title, selected: selection == option.value) {
                    guard selection != option.value else { return }
                    selection = option.value
                }
            }
        }
    }
}

/// A value on a thin track: the switch's sheen fills up to the knob, and
/// the knob is the switch's. `step` snaps from the range's lower bound.
struct DropSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double? = nil
    @Environment(\.isEnabled) private var enabled
    @State private var hovering = false
    @State private var dragging = false

    private static let knob: CGFloat = 16

    var body: some View {
        GeometryReader { geo in
            let travel = max(geo.size.width - Self.knob, 1)
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.strokeStrong)
                    .frame(height: 5)
                Capsule().fill(Drop.sheen)
                    .frame(width: Self.knob / 2 + travel * fraction, height: 5)
                Circle()
                    .fill(Color.white)
                    .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                    .frame(width: Self.knob, height: Self.knob)
                    .scaleEffect(dragging ? 1.15 : (hovering ? 1.08 : 1))
                    .offset(x: travel * fraction)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { drag in
                    dragging = true
                    set(Double((drag.location.x - Self.knob / 2) / travel))
                }
                .onEnded { _ in dragging = false })
        }
        .frame(height: 22)
        .onHover { hovering = enabled && $0 }
        .opacity(enabled ? 1 : 0.4)
        .animation(.spring(response: 0.28, dampingFraction: 0.72), value: dragging)
        .animation(.easeOut(duration: 0.12), value: hovering)
        .accessibilityElement()
        .accessibilityValue(Text(value, format: .number.precision(.fractionLength(0...2))))
        .accessibilityAdjustableAction { direction in
            let nudge = step ?? (range.upperBound - range.lowerBound) / 20
            switch direction {
            case .increment: clampAndSet(value + nudge)
            case .decrement: clampAndSet(value - nudge)
            @unknown default: break
            }
        }
    }

    private var fraction: CGFloat {
        let span = range.upperBound - range.lowerBound
        guard span > 0 else { return 0 }
        return CGFloat(min(max((value - range.lowerBound) / span, 0), 1))
    }

    private func set(_ fraction: Double) {
        let f = min(max(fraction, 0), 1)
        clampAndSet(range.lowerBound + f * (range.upperBound - range.lowerBound))
    }

    private func clampAndSet(_ raw: Double) {
        var v = raw
        if let step, step > 0 {
            v = range.lowerBound + ((v - range.lowerBound) / step).rounded() * step
        }
        v = min(max(v, range.lowerBound), range.upperBound)
        if v != value { value = v }
    }
}
/// A count dialled in steps: round − and + around the figure.
struct DropStepper: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 1
    let label: (Double) -> String

    var body: some View {
        HStack(spacing: 10) {
            DropIconButton(symbol: "minus") { value = max(range.lowerBound, value - step) }
                .disabled(value <= range.lowerBound)
            Text(label(value))
                .font(Drop.mono(11.5, .medium))
                .monospacedDigit()
                .foregroundStyle(Theme.textPrimary)
                .frame(minWidth: 34)
                .contentTransition(.numericText(value: value))
                .animation(.snappy(duration: 0.2), value: value)
            DropIconButton(symbol: "plus") { value = min(range.upperBound, value + step) }
                .disabled(value >= range.upperBound)
        }
    }
}

/// Surfaces a view with a delay taken from how far down its scroll content
/// it sits, so a page of unindexed cards still arrives top to bottom.
/// `space` names the scroll content's coordinate space.
struct DropCascade: ViewModifier {
    let space: String
    @State private var shown = false
    @State private var offsetY: CGFloat?

    func body(content: Content) -> some View {
        // Opacity only. Blurring a card is an offscreen pass the size of the
        // card per frame, and moving one re-frames every AppKit-backed
        // control inside it on the main thread per frame.
        content
            .opacity(shown ? 1 : 0)
            .background(GeometryReader { geo in
                Color.clear.onAppear {
                    offsetY = geo.frame(in: .named(space)).minY
                    run()
                }
            })
    }

    private func run() {
        guard !shown, let offsetY else { return }
        let delay = 0.04 + min(max(Double(offsetY) / 2200, 0), 0.22)
        withAnimation(.easeOut(duration: 0.22).delay(delay)) {
            shown = true
        }
    }
}

/// A capsule: a faint fill, or the accent for the default.
struct DropButtonStyle: ButtonStyle {
    var prominent = false
    var tint: Color? = nil

    func makeBody(configuration: Configuration) -> some View {
        DropButtonBody(configuration: configuration, prominent: prominent, tint: tint)
    }

    private struct DropButtonBody: View {
        let configuration: Configuration
        let prominent: Bool
        let tint: Color?
        @Environment(\.isEnabled) private var enabled
        @State private var hovering = false

        private var lift: Double { configuration.isPressed ? 0.12 : hovering ? 0.05 : 0 }

        var body: some View {
            configuration.label
                .font(Drop.display(12.5, .medium))
                .foregroundStyle(prominent ? AnyShapeStyle(.white) : AnyShapeStyle(tint ?? .primary))
                .padding(.horizontal, 14)
                .frame(height: 28)
                .background {
                    if prominent {
                        Capsule().fill(tint ?? .accentColor)
                            .overlay(Capsule().fill(Color.black.opacity(lift)))
                    } else {
                        Capsule().fill(Color.primary.opacity(0.09 + lift))
                    }
                }
                .opacity(enabled ? 1 : 0.4)
                .contentShape(Capsule())
                .onHover { hovering = $0 }
        }
    }
}

extension ButtonStyle where Self == DropButtonStyle {
    static var drop: DropButtonStyle { DropButtonStyle() }
}
