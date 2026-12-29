import Foundation

@MainActor
enum PasteQuestion {
    /// Ask before pasting text the terminal treats as unsafe — line
    /// breaks a program without bracketed paste would run as typed, or
    /// control sequences. Shows the first lines of what would land.
    @MainActor
    static func ask(_ text: String, answer: @escaping (Bool) -> Void) {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        var preview = lines.prefix(6).map { line in
            line.count > 80 ? String(line.prefix(79)) + "…" : String(line)
        }.joined(separator: "\n")
        if lines.count > 6 { preview += "\n… \(lines.count - 6) more lines" }
        DropAlert(topic: "Paste",
                  title: "Paste \(lines.count == 1 ? "this text" : "\(lines.count) lines")?",
                  message: "This paste can run commands as it lands.",
                  detail: preview,
                  tone: .warn,
                  buttons: ["Paste", "Cancel"],
                  returnAnswers: false)
            .ask { answer($0 == 0) }
    }
}
