import AppKit
import Carbon.HIToolbox

/// A key with modifiers that works from any app. Carbon's own registration:
/// it needs no permission and sees only this one key.
struct HotKey: Equatable {
    /// The key's place on the keyboard, whatever the layout prints on it.
    let code: UInt32
    /// Carbon's modifier bits.
    let modifiers: UInt32

    static let controlGrave = HotKey(code: UInt32(kVK_ANSI_Grave), modifiers: UInt32(controlKey))

    init(code: UInt32, modifiers: UInt32) {
        self.code = code
        self.modifiers = modifiers
    }

    /// nil for a key that has to stay the keyboard's: one without ⌘, ⌃ or ⌥,
    /// unless it is a function key.
    init?(code: UInt16, flags: NSEvent.ModifierFlags) {
        var m = 0
        if flags.contains(.command) { m |= cmdKey }
        if flags.contains(.option) { m |= optionKey }
        if flags.contains(.control) { m |= controlKey }
        let held = m != 0
        if flags.contains(.shift) { m |= shiftKey }
        guard held || Self.functionKeys[Int(code)] != nil else { return nil }
        self.init(code: UInt32(code), modifiers: UInt32(m))
    }

    /// As kept in the settings: "50:4096".
    init?(stored: String) {
        let parts = stored.split(separator: ":").compactMap { UInt32($0) }
        guard parts.count == 2, parts[0] < 128 else { return nil }
        self.init(code: parts[0], modifiers: parts[1])
    }
    var stored: String { "\(code):\(modifiers)" }

    /// "⌃`", in the order macOS writes them.
    var label: String {
        let marks = [(controlKey, "⌃"), (optionKey, "⌥"), (shiftKey, "⇧"), (cmdKey, "⌘")]
            .filter { Int(modifiers) & $0.0 != 0 }.map(\.1).joined()
        return marks + keyName
    }

    private var keyName: String {
        if let named = Self.named[Int(code)] ?? Self.functionKeys[Int(code)] { return named }
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let property = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else { return "key \(code)" }
        let data = Unmanaged<CFData>.fromOpaque(property).takeUnretainedValue() as Data
        var dead: UInt32 = 0, length = 0, characters = [UniChar](repeating: 0, count: 4)
        let status = data.withUnsafeBytes { bytes in
            UCKeyTranslate(bytes.bindMemory(to: UCKeyboardLayout.self).baseAddress!, UInt16(code), UInt16(kUCKeyActionDisplay), 0,
                           UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysMask), &dead, 4, &length, &characters)
        }
        guard status == noErr, length > 0 else { return "key \(code)" }
        return String(utf16CodeUnits: characters, count: length).uppercased()
    }

    private static let named: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_Tab: "⇥", kVK_Escape: "⎋", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟", kVK_ANSI_KeypadEnter: "⌤",
    ]
    private static let functionKeys: [Int: String] = Dictionary(uniqueKeysWithValues: [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10, kVK_F11, kVK_F12,
        kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ].enumerated().map { ($1, "F\($0 + 1)") })

    /// macOS keeps this one for itself, such as ⌘Space.
    var isSystems: Bool {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr,
              let keys = list?.takeRetainedValue() as? [[String: Any]] else { return false }
        return keys.contains {
            $0[kHISymbolicHotKeyEnabled as String] as? Bool == true
                && ($0[kHISymbolicHotKeyCode as String] as? NSNumber)?.uint32Value == code
                && ($0[kHISymbolicHotKeyModifiers as String] as? NSNumber)?.uint32Value == modifiers
        }
    }
}

/// One registered key, for as long as this lives.
@MainActor
final class HotKeyRegistration {
    private var ref: EventHotKeyRef?
    private var handler: EventHandlerRef?
    fileprivate let action: () -> Void

    /// nil when another app or macOS has the key.
    init?(_ key: HotKey, action: @escaping () -> Void) {
        self.action = action
        guard !key.isSystems else { return nil }
        var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        // The app registers no other key, so there is none to tell it from.
        let installed = InstallEventHandler(GetEventDispatcherTarget(), { _, _, me in
            guard let me else { return OSStatus(eventNotHandledErr) }
            let registration = Unmanaged<HotKeyRegistration>.fromOpaque(me).takeUnretainedValue()
            MainActor.assumeIsolated { registration.action() }
            return noErr
        }, 1, &kind, Unmanaged.passUnretained(self).toOpaque(), &handler)
        guard installed == noErr,
              RegisterEventHotKey(key.code, key.modifiers, EventHotKeyID(signature: 0x4358_5154 /* CXQT */, id: 1),
                                  GetEventDispatcherTarget(), OptionBits(kEventHotKeyExclusive), &ref) == noErr
        else { return nil }
    }

    isolated deinit {
        if let ref { UnregisterEventHotKey(ref) }
        if let handler { RemoveEventHandler(handler) }
    }
}
