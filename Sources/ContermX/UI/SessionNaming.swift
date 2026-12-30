import AppKit
import CxCore
import SwiftUI

/// The session that is being given a name where it stands: beside the switcher's
/// list, or over its tabs in the overview.
@MainActor
final class SessionNaming: ObservableObject {
    @Published private(set) var session: Cx.SessionInfo?
    @Published var draft = ""
    /// How often one was done: what had the keyboard before takes it back.
    @Published private(set) var ends = 0

    var isOn: Bool { session != nil }

    /// A lone shell has no record to hold a name.
    static func canName(_ s: Cx.SessionInfo) -> Bool { s.panes != [s.id] }

    func begin(_ s: Cx.SessionInfo) {
        guard Self.canName(s) else { return }
        end(keeping: false)
        draft = s.label ?? ""
        session = s
    }

    func end(keeping: Bool) {
        guard let s = session else { return }
        session = nil
        ends += 1
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if keeping, name != s.label ?? "" {
            (NSApp?.delegate as? AppDelegate)?.sessions.label(s.id, name.isEmpty ? nil : name)
        }
    }

    /// True when the key was used. The rest is for the field.
    func key(_ event: NSEvent) -> Bool {
        switch TextEditingKeys.route(event, in: NSApp.keyWindow) {
        case .done: return true
        case .deliver: return false
        case .notForText: break
        }
        // An input method picks its words with these keys.
        if (NSApp.keyWindow?.firstResponder as? NSTextView)?.hasMarkedText() == true { return false }
        switch event.keyCode {
        case 53: end(keeping: false)
        case 36, 76: end(keeping: true)
        default: return event.modifierFlags.contains(.command)
        }
        return true
    }
}

/// A session's number on its machine, as on the cap of the key that is typed for it.
struct SessionNumber: View {
    let number: Int?
    var size: CGFloat = 17

    var body: some View {
        if let number {
            Text(verbatim: "\(number)")
                .font(.system(size: size * 0.65, weight: .bold, design: .rounded)).monospacedDigit()
                .padding(.horizontal, size * 0.28)
                .frame(minWidth: size, minHeight: size, maxHeight: size)
                .background(RoundedRectangle(cornerRadius: size * 0.3, style: .continuous).fill(Color.primary.opacity(0.13)))
                .fixedSize()
                .accessibilityLabel("Number \(number)")
        }
    }
}

/// Marks the session that the window shows.
struct HereMark: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Text("Here").font(Drop.display(10.5, .semibold)).foregroundStyle(scheme == .dark ? Color.black : .white)
            .padding(.horizontal, 6).frame(height: 16)
            .background(Capsule().fill(Color.primary.opacity(0.85)))
            .fixedSize()
    }
}

/// Number and name, and a field in place of the name while it gets another.
struct SessionTitle: View {
    let session: Cx.SessionInfo
    var size: CGFloat = 14
    @ObservedObject var naming: SessionNaming
    @Environment(\.colorScheme) private var scheme

    private var isNaming: Bool { naming.session?.id == session.id }

    var body: some View {
        HStack(spacing: size * 0.5) {
            SessionNumber(number: session.number, size: (size * 1.3).rounded())
            if isNaming {
                // Left empty, it goes by this again.
                NeonCaretField(text: $naming.draft, placeholder: session.title, fontSize: size, lightBackground: scheme == .light, startsSelected: true)
                    .frame(maxWidth: 240, minHeight: size * 1.5, maxHeight: size * 1.5)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.primary.opacity(0.1)))
                    .padding(.vertical, -3)
                    .transition(.opacity)
                    .accessibilityLabel("Name of the session")
            } else {
                Text(session.name).font(.system(size: size, weight: .semibold)).lineLimit(1)
            }
        }
        .animation(Theme.Spring.snappy, value: isNaming)
    }
}
