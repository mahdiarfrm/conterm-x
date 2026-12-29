import CxCore
import Foundation

/// What is typed into a shell that tells nothing of itself, such as one at the
/// other end of an `ssh`. It is read from the screen: what stood in the line
/// before the first key is the prompt, and what is there more when the line ends
/// is the command. A password shows nothing and so leaves nothing to read. When
/// in doubt there is no command: a wrong one is worse than none.
struct FarShell {
    private(set) var command: (line: String, began: Date)?
    /// The prompts of shells seen so far; one of them back means that the command
    /// is over.
    private var prompts: [Prompt] = []
    /// What stood in the line before the first key.
    private var before: String?
    /// The line was sent off, and is whole once its end comes back.
    private(set) var awaitsEcho = false
    /// What was typed last at a prompt opened another shell.
    var isInside = false

    /// Before the keys go out. `row` is the cursor's, up to the cursor.
    mutating func typed(_ d: Data, row: () -> String) {
        if d == Data([0x03]) || d == Data([0x04]) { (before, awaitsEcho) = (nil, false); return }
        if before == nil {
            let row = row()
            if command != nil {
                // Meant for the program that runs, unless that has ended.
                guard isPrompt(row) else { return }
                command = nil
            }
            before = row
        }
        if d.last == 0x0D || d.last == 0x0A { awaitsEcho = true }
    }

    /// `line` is all of it, as it stands when it ends.
    mutating func echoed(_ line: String) {
        let before = before ?? ""
        (self.before, awaitsEcho) = (nil, false)
        guard let prompt = Prompt(before), line.hasPrefix(before), prompt.isShell || isPrompt(before) else { return }
        // What some shells show at the right edge is no part of it.
        let typed = line.dropFirst(before.count).trimmingCharacters(in: .whitespaces).components(separatedBy: String(repeating: " ", count: 6))[0]
        guard !typed.isEmpty else { return }
        if !prompts.contains(where: prompt.isSame) { prompts = prompts.suffix(7) + [prompt] }
        // The next prompt is that of the shell it opens.
        isInside = isInside || ShellLine.opensShell(typed)
        guard !ShellLine.opensShell(typed), !["exit", "logout"].contains(typed) else { return }
        command = (typed, Date())
    }

    /// The cursor's row some time after something was printed. Whether the
    /// command is over.
    mutating func rests(at row: String) -> Bool {
        guard command != nil, isPrompt(row) else { return false }
        command = nil
        return true
    }

    private func isPrompt(_ row: String) -> Bool { Prompt(row).map { p in prompts.contains(where: p.isSame) } ?? false }

    /// A prompt, to be known again in another folder or at another time.
    struct Prompt: Equatable {
        let text: String
        /// Its first word up to the folder, with every number the same.
        private let lead: String
        private let end: Character

        init?(_ row: String) {
            text = row.trimmingCharacters(in: .whitespaces)
            guard let last = text.last else { return nil }
            end = last
            var lead = ""
            for c in text.prefix(while: { !" \t:/~".contains($0) }) {
                if !c.isNumber { lead.append(c) } else if lead.last != "0" { lead.append("0") }
            }
            self.lead = lead
        }

        /// Whether it can be a shell's. Questions end otherwise, and so do the
        /// prompts of most programs that take commands of their own.
        var isShell: Bool {
            if let first = text.first, "➜❯λ»→╰└▶".contains(first) { return true }
            if "$#%❯➜λ»›▶".contains(end) { return true }
            return end == ">" && text.contains { "@~/\\".contains($0) }
        }

        func isSame(as other: Prompt) -> Bool {
            if text == other.text { return true }
            guard !lead.isEmpty, lead == other.lead else { return false }
            // After a mark of its own, a prompt may end with whatever is of
            // interest, such as the branch.
            return end == other.end || !lead.contains { $0.isLetter || $0.isNumber }
        }
    }
}
