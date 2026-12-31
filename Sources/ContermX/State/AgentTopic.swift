import CxCore
import Foundation

/// What an agent's chat is about, for the name of its tab.
enum AgentTopic {
    /// The chat in the title of a pane where an agent is open; see
    /// `AgentTitle.chat`. Claude Code gives its name also without a mark. A title that a shell set before is a folder, or
    /// the command line that the agent was started with.
    static func inTitle(_ title: String, of tool: AgentTool, startedWith command: String? = nil) -> String?? {
        if let marked = AgentTitle.chat(in: title) { return marked }
        let name = title.trimmingCharacters(in: .whitespaces)
        guard tool == .claude, !name.isEmpty, name != command, !name.hasPrefix("/"), !name.hasPrefix("~"), !name.hasPrefix("…/"),
              !Ghostty.SurfaceController.looksLikeUserAtHostPath(name),
              !ShellLine.commands(in: name).contains(where: { $0[0].split(separator: "/").last?.hasPrefix("claude") == true }) else { return nil }
        return .some(AgentTitle.isUnnamed(name) ? nil : AgentTitle.clipped(name))
    }

    /// Reads the topic of the pane's chat from its transcript, off the main
    /// thread, if its title hasn't given one.
    @MainActor static func fill(_ pane: Pane) {
        guard pane.agentTopic == nil, let path = pane.agentTranscriptPath else { return }
        Task.detached(priority: .utility) { [weak pane] in
            guard let topic = read(path) else { return }
            await MainActor.run {
                // Not over a title that came meanwhile, or another chat.
                guard let pane, pane.agentTopic == nil, pane.agentTranscriptPath == path else { return }
                pane.agentTopic = topic
            }
        }
    }

    /// A transcript's own title, else the first thing asked in it. Only its
    /// two ends are read: it can be hundreds of megabytes.
    static func read(_ path: String) -> String? {
        guard let file = FileHandle(forReadingAtPath: path) else { return nil }
        defer { try? file.close() }
        let span = 256 * 1024
        let head = (try? file.read(upToCount: span)) ?? Data()
        var tail = Data()
        if let end = try? file.seekToEnd(), end > UInt64(span) {
            try? file.seek(toOffset: max(UInt64(span), end - min(end, UInt64(span))))
            tail = (try? file.readToEnd()) ?? Data()
        }
        return topic(in: [head, tail])
    }

    static func topic(in parts: [Data]) -> String? {
        var given: String?, made: String?, asked: String?
        for part in parts {
            for line in part.split(separator: UInt8(ascii: "\n")) {
                guard let o = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] else { continue }
                switch o["type"] as? String {
                case "custom-title": given = o["customTitle"] as? String ?? given
                case "ai-title": made = o["aiTitle"] as? String ?? made
                case "user" where asked == nil && o["isMeta"] as? Bool != true:
                    asked = prompt((o["message"] as? [String: Any])?["content"])
                case "event_msg" where asked == nil:
                    if let p = o["payload"] as? [String: Any], p["type"] as? String == "user_message" { asked = prompt(p["message"]) }
                default: break
                }
            }
        }
        return [given, made, asked].compactMap { $0.map(AgentTitle.clipped) }.first { !$0.isEmpty }
    }

    /// What a person typed, and not a command's output or a tool's result.
    private static func prompt(_ content: Any?) -> String? {
        let text = content as? String
            ?? (content as? [[String: Any]])?.first { $0["type"] as? String == "text" }?["text"] as? String
        guard let line = text?.split(whereSeparator: \.isNewline).first.map(String.init)?.trimmingCharacters(in: .whitespaces),
              !line.isEmpty, !line.hasPrefix("<") else { return nil }
        return line
    }
}
