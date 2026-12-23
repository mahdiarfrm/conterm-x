import SwiftUI

/// A few lines of shell in a theme's colours and at a font size: what a
/// choice of look will be like to work in.
struct TerminalSample: View {
    let colors: TerminalColors
    let fontSize: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("\(prompt)git status -s\n\(ink("M", 1)) app.js\n\(ink("A", 2)) server/index.js")
            Text("\(prompt)git diff\n\(ink("@@ -1,2 +1,2 @@", 6))\n\(ink("-const port = 3000", 1))\n\(ink("+const port = 8080", 2))")
            HStack(spacing: 0) {
                Text(prompt)
                Rectangle().fill(colors.cursor.map(Color.init(rgb:)) ?? Color(rgb: colors.foreground))
                    .frame(width: fontSize * 0.6, height: fontSize * 1.2)
            }
        }
        .font(.system(size: fontSize, design: .monospaced))
        .foregroundStyle(Color(rgb: colors.foreground))
        .lineSpacing(fontSize * 0.1)
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(rgb: colors.background))
        .clipShape(shape)
        .overlay(shape.strokeBorder(.primary.opacity(0.15), lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sample of the terminal in these colours")
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 12, style: .continuous) }
    private var prompt: Text { Text("\(ink("~/site", 4)) \(ink("❯", 2)) ") }
    private func ink(_ s: String, _ ansi: Int) -> Text { Text(s).foregroundStyle(colors.ansi(ansi)) }
}
