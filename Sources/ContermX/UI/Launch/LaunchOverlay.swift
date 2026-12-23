import SwiftUI

/// The launch animation: a sheet of glass over the window, with the wordmark
/// coming out of a blur at the lower left while dots gather into its X, the
/// app's mark above it and the tagline below. To leave, the words blur away and the glass clears off the
/// terminal. Two and a half seconds, played once per mount; nothing draws once
/// it's gone.
struct LaunchIntro: View {
    let light: Bool
    let onFinish: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var markIn = false
    /// The dots have given way to the X itself.
    @State private var isGlass = false
    @State private var dots = GatheringLetter()
    /// The blur is off, so the X may take its colour.
    @State private var isSharp = false
    @State private var linesIn = false
    /// The words blur and fade first…
    @State private var wordsOut = false
    /// …then the glass clears off it.
    @State private var groundOut = false

    /// How long the violet takes to be drawn in.
    static let violet = 0.65
    private let markHeight: CGFloat = 96
    private let margin: CGFloat = 56

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            let mark = WelcomeWordmark(style: WelcomeColor.wordmark(light), height: markHeight, isSharp: isSharp,
                                       letterOpacity: isGlass ? 1 : 0)
            let top = size.height - 206
            ZStack(alignment: .topLeading) {
                WelcomeGlass(light: light)
                    .opacity(groundOut ? 0 : 1)
                ZStack(alignment: .topLeading) {
                    ContermGlyph().fill(.primary).frame(width: 30, height: 30)
                        .opacity(linesIn ? 1 : 0)
                        .offset(x: margin + 2, y: top - 50 + (linesIn ? 0 : 9))
                    mark
                        .blur(radius: markIn ? 0 : 22)
                        .opacity(markIn ? 1 : 0)
                        .offset(x: margin, y: top)
                    WelcomeTagline(light: light)
                        .opacity(linesIn ? 1 : 0)
                        .offset(x: margin + 4, y: top + markHeight + 22 + (linesIn ? 0 : 9))
                }
                .blur(radius: wordsOut ? 18 : 0)
                .opacity(wordsOut ? 0 : 1)
                .offset(y: wordsOut ? -16 : 0)
                if !reduceMotion {
                    DotPlayer { now in
                        dots.frame(now, at: LetterPlace(in: CGRect(x: margin, y: top, width: mark.width, height: markHeight)),
                                   act: wordsOut ? .leave : .gather)
                    }
                    .allowsHitTesting(false)
                }
            }
            .frame(width: size.width, height: size.height, alignment: .topLeading)
        }
        .allowsHitTesting(!groundOut)
        .task { await play() }
    }

    private func play() async {
        if reduceMotion {
            isGlass = true
            withAnimation(.easeOut(duration: 0.3)) {
                markIn = true; linesIn = true
            }
            guard await pause(1100) else { return }
            withAnimation(.easeInOut(duration: 0.35)) {
                wordsOut = true; groundOut = true
            }
            guard await pause(380) else { return }
            onFinish()
            return
        }
        guard await pause(80) else { return }
        withAnimation(.easeOut(duration: 0.65)) { markIn = true }
        guard await pause(250) else { return }
        withAnimation(.spring(response: 0.5, dampingFraction: 0.78)) { linesIn = true }
        guard await pause(Int(GatheringLetter.melt * 1000) - 250) else { return }
        withAnimation(.easeInOut(duration: 0.26)) { isGlass = true }
        guard await pause(150) else { return }
        isSharp = true
        // Long enough for the violet to be drawn in, and seen.
        guard await pause(Int(Self.violet * 1000) + 250) else { return }
        withAnimation(.timingCurve(0.4, 0, 0.6, 1, duration: 0.4)) { wordsOut = true }
        guard await pause(150) else { return }
        withAnimation(.timingCurve(0.4, 0, 0.2, 1, duration: 0.5)) { groundOut = true }
        guard await pause(520) else { return }
        onFinish()
    }

    private func pause(_ milliseconds: Int) async -> Bool {
        (try? await Task.sleep(for: .milliseconds(milliseconds))) != nil
    }
}

/// Mounts the launch animation with the tint latched, so changing it while
/// the intro plays can't restyle it mid-sequence.
struct LaunchOverlayHost: View {
    let onFinish: () -> Void
    @State private var light: Bool

    init(light: Bool, onFinish: @escaping () -> Void) {
        _light = State(initialValue: light)
        self.onFinish = onFinish
    }

    var body: some View {
        LaunchIntro(light: light, onFinish: onFinish)
    }
}
