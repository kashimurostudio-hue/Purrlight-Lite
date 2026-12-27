import AppKit
import Carbon.HIToolbox

/// A global keyboard shortcut: a virtual key code plus modifier keys.
struct Shortcut: Codable, Hashable {
    var keyCode: UInt32
    var modifierFlags: UInt

    static let relevantModifiers: NSEvent.ModifierFlags = [.command, .option, .control, .shift]

    init(keyCode: UInt32, modifiers: NSEvent.ModifierFlags) {
        self.keyCode = keyCode
        self.modifierFlags = modifiers.intersection(Self.relevantModifiers).rawValue
    }

    var modifiers: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifierFlags) }

    var carbonModifiers: UInt32 {
        var result: UInt32 = 0
        if modifiers.contains(.command) { result |= UInt32(cmdKey) }
        if modifiers.contains(.option) { result |= UInt32(optionKey) }
        if modifiers.contains(.control) { result |= UInt32(controlKey) }
        if modifiers.contains(.shift) { result |= UInt32(shiftKey) }
        return result
    }

    /// Function keys may be used alone; other keys need ⌘, ⌥ or ⌃.
    var isValidGlobalShortcut: Bool {
        if Self.functionKeyCodes.contains(Int(keyCode)) { return true }
        return !modifiers.intersection([.command, .option, .control]).isEmpty
    }

    var displayString: String {
        var text = ""
        if modifiers.contains(.control) { text += "⌃" }
        if modifiers.contains(.option) { text += "⌥" }
        if modifiers.contains(.shift) { text += "⇧" }
        if modifiers.contains(.command) { text += "⌘" }
        return text + Self.keyName(for: keyCode)
    }

    // MARK: - Key names

    private static let functionKeyCodes: Set<Int> = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ]

    private static let specialKeyNames: [Int: String] = [
        kVK_Return: "↩", kVK_Tab: "⇥", kVK_Space: "Space", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦",
        kVK_Escape: "⎋", kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_Home: "↖", kVK_End: "↘", kVK_PageUp: "⇞", kVK_PageDown: "⇟",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6",
        kVK_F7: "F7", kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12",
        kVK_F13: "F13", kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17",
        kVK_F18: "F18", kVK_F19: "F19", kVK_F20: "F20",
    ]

    static func keyName(for keyCode: UInt32) -> String {
        if let name = specialKeyNames[Int(keyCode)] { return name == "Space" ? L10n.text("Space") : name }
        return character(for: keyCode)?.uppercased() ?? "#\(keyCode)"
    }

    /// Uses the current ASCII-capable layout so Cyrillic layouts still show Latin letters.
    private static func character(for keyCode: UInt32) -> String? {
        guard let source = TISCopyCurrentASCIICapableKeyboardLayoutInputSource()?.takeRetainedValue(),
              let rawLayout = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        let layoutData = Unmanaged<CFData>.fromOpaque(rawLayout).takeUnretainedValue() as Data
        var deadKeyState: UInt32 = 0
        var chars = [UniChar](repeating: 0, count: 4)
        var length = 0
        let status = layoutData.withUnsafeBytes { buffer -> OSStatus in
            guard let base = buffer.baseAddress else { return OSStatus(paramErr) }
            return UCKeyTranslate(base.assumingMemoryBound(to: UCKeyboardLayout.self),
                                  UInt16(keyCode), UInt16(kUCKeyActionDisplay), 0,
                                  UInt32(LMGetKbdType()), OptionBits(kUCKeyTranslateNoDeadKeysBit),
                                  &deadKeyState, chars.count, &length, &chars)
        }
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: chars, count: length)
    }
}

/// Actions that can have a global shortcut.
enum ShortcutAction: String, CaseIterable, Codable, Identifiable {
    case brightnessLow
    case brightnessHigh
    case toggleKeepAwake
    case openFileShelf

    static let screenActions: [ShortcutAction] = [.brightnessLow, .brightnessHigh]

    var id: String { rawValue }

    var hotKeyID: UInt32 {
        switch self {
        case .openFileShelf: 7
        case .toggleKeepAwake: 4
        case .brightnessLow: 5
        case .brightnessHigh: 6
        }
    }

    var title: String {
        switch self {
        case .openFileShelf: L10n.text("Open File Shelf")
        case .brightnessLow: L10n.text("Minimum Brightness")
        case .brightnessHigh: L10n.text("Maximum Brightness")
        case .toggleKeepAwake: L10n.text("Start or Stop")
        }
    }

    /// Default assignment when the action has never been configured; `nil` means unassigned.
    var defaultShortcut: Shortcut? {
        switch self {
        case .openFileShelf: Shortcut(keyCode: UInt32(kVK_ANSI_F), modifiers: [.control, .option, .command])
        case .brightnessLow: Shortcut(keyCode: UInt32(kVK_DownArrow), modifiers: [.control, .option, .command])
        case .brightnessHigh: Shortcut(keyCode: UInt32(kVK_UpArrow), modifiers: [.control, .option, .command])
        case .toggleKeepAwake: Shortcut(keyCode: UInt32(kVK_ANSI_0), modifiers: [.control, .option, .command])
        }
    }
}
