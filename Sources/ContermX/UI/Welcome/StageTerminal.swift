import SwiftUI

/// A terminal window of glass that types a short session by itself. It stays
/// on stage from the second page on: the sample of a look, then this Mac
/// among others, then what an agent opens a pane in.
struct StageTerminal: View {
    let colors: TerminalColors
    let fontSize: Double
    let isBlurred: Bool
    /// An agent has a pane beside the shell.
    let isSplit: Bool
    /// Clears for the real terminal under it.
    let isEmpty: Bool
    /// How far each script is typed.
    let ticks, agentTicks: Int
    /// Turns the light along the frame's edge.
    let glint: Double

    static let size = CGSize(width: 660, height: 430)

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        let frame = RoundedRectangle(cornerRadius: 31, style: .continuous)
        face(colors)
            .clipShape(shape)
            .padding(5)
            // Glass drawn by hand: the system's doesn't follow a tilt.
            .background(alignment: .center) {
                frame.fill(.white.opacity(0.07)).mask { ring(frame, shape.inset(by: 5)) }
            }
            .overlay {
                frame.strokeBorder(edge, lineWidth: 1.25)
                shape.inset(by: 5).stroke(edge.opacity(0.45), lineWidth: 0.75)
            }
            .background {
                frame.fill(.black).blur(radius: 44).offset(y: 30).opacity(0.5)
                    .mask { ring(Rectangle().inset(by: -140), frame) }
            }
            .frame(width: Self.size.width + 10, height: Self.size.height + 10)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Sample of the terminal with these settings")
    }

    /// Bright where the light falls on it and across from there.
    private var edge: AngularGradient {
        let low = Color.white.opacity(0.16), high = Color.white.opacity(0.95)
        return AngularGradient(stops: [.init(color: high, location: 0), .init(color: low, location: 0.16), .init(color: low, location: 0.38),
                                       .init(color: .white.opacity(0.6), location: 0.5), .init(color: low, location: 0.62),
                                       .init(color: low, location: 0.84), .init(color: high, location: 1)],
                               center: .center, angle: .degrees(glint))
    }

    private func ring(_ outer: some Shape, _ inner: some Shape) -> some View {
        outer.overlay(inner.blendMode(.destinationOut)).compositingGroup()
    }

    private func face(_ c: TerminalColors) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ForEach(0..<3) { _ in Circle().fill(Color(rgb: c.foreground).opacity(0.22)).frame(width: 12, height: 12) }
                Spacer()
            }
            .overlay(Text("site").font(.system(size: 13, weight: .medium)).foregroundStyle(Color(rgb: c.foreground).opacity(0.6)))
            .padding(.horizontal, 20)
            .frame(height: 46)
            HStack(spacing: 0) {
                Script(lines: Self.session, ticks: ticks, colors: c, size: fontSize, hasCursor: !isSplit)
                if isSplit {
                    Rectangle().fill(Color(rgb: c.foreground).opacity(0.14)).frame(width: 1).padding(.vertical, 12)
                        .transition(.opacity)
                    Script(lines: Self.agent, ticks: agentTicks, colors: c, size: fontSize, hasCursor: true)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
        }
        .opacity(isEmpty ? 0 : 1)
        .animation(.easeOut(duration: 0.25), value: isEmpty)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(Color(rgb: c.background).opacity(isBlurred ? 0.72 : 1))
    }

    // MARK: - What it types

    struct Line {
        var command: String?
        /// Text with its ANSI colour, or the text's own.
        var output: [(String, Int?)] = []
    }

    static let session = [
        Line(command: "git status -s"), Line(output: [(" M", 1), (" app.js", nil)]), Line(output: [("A ", 2), (" server/index.js", nil)]),
        Line(command: "git diff app.js"), Line(output: [("@@ -1,2 +1,2 @@", 6)]),
        Line(output: [("-const port = 3000", 1)]), Line(output: [("+const port = 8080", 2)]),
        Line(command: "npm start"), Line(output: [("ready", 2), (" on ", nil), ("http://localhost:8080", 4)]), Line(command: ""),
    ]
    static let agent = [
        Line(command: "claude"), Line(output: [("● ", 5), ("Reading server/index.js", nil)]),
        Line(output: [("● ", 5), ("Running the tests", nil)]), Line(output: [("  12 passed", 2)]),
        Line(output: [("● ", 5), ("Writing the fix…", nil)]),
    ]

    struct Script: View {
        let lines: [Line]
        let ticks: Int
        let colors: TerminalColors
        let size: Double
        let hasCursor: Bool

        private static let pause = 9
        private static func length(_ l: Line) -> Int { l.command.map { $0.count + pause } ?? 3 }
        static func length(_ lines: [Line]) -> Int { lines.reduce(0) { $0 + length($1) } }

        var body: some View {
            let shown = self.shown
            VStack(alignment: .leading, spacing: size * 0.3) {
                ForEach(shown.indices, id: \.self) { i in
                    HStack(spacing: 0) {
                        shown[i]
                        if hasCursor, i == shown.count - 1 {
                            Rectangle().fill(Color(rgb: colors.cursor ?? colors.foreground))
                                .frame(width: size * 0.6, height: size * 1.2)
                        }
                    }
                }
            }
            .font(.system(size: size, design: .monospaced))
            .foregroundStyle(Color(rgb: colors.foreground))
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
        }

        private var shown: [Text] {
            var left = ticks, out: [Text] = []
            for line in lines {
                let need = Self.length(line)
                if let command = line.command {
                    out.append(Text("\(ink("~/site", 4)) \(ink("❯", 2)) \(Text(verbatim: String(command.prefix(left))))"))
                } else {
                    guard left >= need else { return out }
                    out.append(line.output.reduce(Text(verbatim: "")) { Text("\($0)\(ink($1.0, $1.1))") })
                }
                guard left >= need else { return out }
                left -= need
            }
            return out
        }

        private func ink(_ s: String, _ ansi: Int?) -> Text {
            Text(verbatim: s).foregroundStyle(ansi.map(colors.ansi) ?? Color(rgb: colors.foreground))
        }
    }
}

/// Types the terminal's scripts. Apart from the view, so every copy of the
/// terminal shows the same.
@MainActor
final class StageTypist: ObservableObject {
    @Published private(set) var session = 0
    @Published private(set) var agent = 0

    func typeSession(still: Bool) async { await type(StageTerminal.session, \.session, still) }

    func typeAgent(_ isOn: Bool, still: Bool) async {
        agent = 0
        if isOn { await type(StageTerminal.agent, \.agent, still) }
    }

    private func type(_ lines: [StageTerminal.Line], _ at: ReferenceWritableKeyPath<StageTypist, Int>, _ still: Bool) async {
        let all = StageTerminal.Script.length(lines)
        guard !still else { self[keyPath: at] = all; return }
        guard self[keyPath: at] < all else { return }
        try? await Task.sleep(for: .milliseconds(650))
        while self[keyPath: at] < all, !Task.isCancelled {
            self[keyPath: at] += 1
            try? await Task.sleep(for: .milliseconds(34))
        }
    }
}
