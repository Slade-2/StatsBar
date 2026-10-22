import AppKit
import Carbon
import Foundation

/// A global hot key stored as Carbon key code + Carbon modifier bits.
struct HotkeyConfig: Codable, Equatable {
    var keyCode: UInt32
    var carbonModifiers: UInt32
    var displayString: String

    /// Default is Command + ` (the key above Tab).
    static let `default` = HotkeyConfig(
        keyCode: UInt32(kVK_ANSI_Grave),
        carbonModifiers: UInt32(cmdKey),
        displayString: "⌘`"
    )

    static let screenshotDefault = HotkeyConfig(
        keyCode: UInt32(kVK_ANSI_A),
        carbonModifiers: UInt32(optionKey) | UInt32(cmdKey),
        displayString: "⌥⌘A"
    )

    static let pinDefault = HotkeyConfig(
        keyCode: UInt32(kVK_ANSI_P),
        carbonModifiers: UInt32(optionKey) | UInt32(cmdKey),
        displayString: "⌥⌘P"
    )

    func matches(_ other: HotkeyConfig) -> Bool {
        keyCode == other.keyCode && carbonModifiers == other.carbonModifiers
    }

    // MARK: - Recording

    static func from(event: NSEvent) -> HotkeyConfig {
        HotkeyConfig(
            keyCode: UInt32(event.keyCode),
            carbonModifiers: carbonModifiers(from: event.modifierFlags),
            displayString: displayString(
                keyCode: event.keyCode,
                characters: event.charactersIgnoringModifiers,
                modifiers: event.modifierFlags
            )
        )
    }

    static func carbonModifiers(from flags: NSEvent.ModifierFlags) -> UInt32 {
        var modifiers: UInt32 = 0
        if flags.contains(.control) { modifiers |= UInt32(controlKey) }
        if flags.contains(.option) { modifiers |= UInt32(optionKey) }
        if flags.contains(.shift) { modifiers |= UInt32(shiftKey) }
        if flags.contains(.command) { modifiers |= UInt32(cmdKey) }
        return modifiers
    }

    static func isCancelKey(_ keyCode: UInt16) -> Bool {
        keyCode == UInt16(kVK_Escape)
    }

    static func displayString(
        keyCode: UInt16,
        characters: String?,
        modifiers: NSEvent.ModifierFlags
    ) -> String {
        var result = ""
        if modifiers.contains(.control) { result += "⌃" }
        if modifiers.contains(.option) { result += "⌥" }
        if modifiers.contains(.shift) { result += "⇧" }
        if modifiers.contains(.command) { result += "⌘" }
        result += keyName(keyCode: keyCode, characters: characters)
        return result
    }

    // MARK: - Validation

    /// Rejection reason for recording; nil means the combination is acceptable.
    var rejectionMessage: String? {
        if carbonModifiers == 0 {
            return "需要至少一个修饰键（⌘ / ⌃ / ⌥ / ⇧），纯单键容易误触"
        }
        if carbonModifiers & (UInt32(cmdKey) | UInt32(controlKey)) == 0 {
            return "macOS Sequoia 起，纯 Option/Shift 的全局热键在其他应用内无效"
        }
        return nil
    }

    /// Accepted but likely to conflict with system or common app shortcuts.
    var conflictWarning: String? {
        if keyCode == UInt32(kVK_Tab), carbonModifiers == UInt32(cmdKey) {
            return "⌘Tab 会被系统 App 切换器抢走，可能无法触发"
        }
        if keyCode == UInt32(kVK_Space), carbonModifiers == UInt32(cmdKey) {
            return "⌘Space 会顶掉聚焦搜索，建议换一个组合"
        }
        if keyCode == UInt32(kVK_Tab), carbonModifiers == UInt32(controlKey) {
            return "⌃Tab 被多数应用用于切换标签页，可能无法触发"
        }
        return nil
    }

    private static func keyName(keyCode: UInt16, characters: String?) -> String {
        if let named = specialKeyNames[keyCode] {
            return named
        }
        if let characters,
           !characters.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return characters.uppercased()
        }
        return "按键#\(keyCode)"
    }

    private static let specialKeyNames: [UInt16: String] = [
        UInt16(kVK_Return): "↩",
        UInt16(kVK_Tab): "⇥",
        UInt16(kVK_Space): "Space",
        UInt16(kVK_Delete): "⌫",
        UInt16(kVK_ForwardDelete): "⌦",
        UInt16(kVK_Home): "↖",
        UInt16(kVK_End): "↘",
        UInt16(kVK_PageUp): "⇞",
        UInt16(kVK_PageDown): "⇟",
        UInt16(kVK_LeftArrow): "←",
        UInt16(kVK_RightArrow): "→",
        UInt16(kVK_DownArrow): "↓",
        UInt16(kVK_UpArrow): "↑",
        UInt16(kVK_F1): "F1",
        UInt16(kVK_F2): "F2",
        UInt16(kVK_F3): "F3",
        UInt16(kVK_F4): "F4",
        UInt16(kVK_F5): "F5",
        UInt16(kVK_F6): "F6",
        UInt16(kVK_F7): "F7",
        UInt16(kVK_F8): "F8",
        UInt16(kVK_F9): "F9",
        UInt16(kVK_F10): "F10",
        UInt16(kVK_F11): "F11",
        UInt16(kVK_F12): "F12"
    ]
}
