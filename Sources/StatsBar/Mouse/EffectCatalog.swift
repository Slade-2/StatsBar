import JayceMouseCore

enum EffectCatalog {
    static func choices(for gesture: ButtonGesture) -> [MouseEffect] {
        MouseEffect.allCases.filter { $0 != .spacesAndMissionControl || gesture == .drag }
    }

    static func title(for effect: MouseEffect) -> String {
        switch effect {
        case .none: return "无"
        case .missionControl: return "Mission Control"
        case .appExpose: return "App Exposé"
        case .showDesktop: return "显示桌面"
        case .moveLeftSpace: return "切换到左侧桌面"
        case .moveRightSpace: return "切换到右侧桌面"
        case .back: return "后退"
        case .forward: return "前进"
        case .shortcut: return "自定义快捷键"
        case .spacesAndMissionControl: return "Spaces 与 Mission Control"
        }
    }

    static func title(for gesture: ButtonGesture) -> String {
        switch gesture {
        case .click: return "单击"
        case .hold: return "按住"
        case .drag: return "拖拽"
        case .doubleClick: return "双击"
        case .tripleClick: return "三击"
        case .scroll: return "滚动"
        }
    }
}

enum KeyNames {
    private static let names: [UInt16: String] = [
        0: "A", 1: "S", 2: "D", 3: "F", 4: "H", 5: "G", 6: "Z", 7: "X", 8: "C", 9: "V", 11: "B", 12: "Q",
        13: "W", 14: "E", 15: "R", 16: "Y", 17: "T", 18: "1", 19: "2", 20: "3", 21: "4", 22: "6", 23: "5",
        24: "=", 25: "9", 26: "7", 27: "-", 28: "8", 29: "0", 30: "]", 31: "O", 32: "U", 33: "[", 34: "I",
        35: "P", 36: "↩", 37: "L", 38: "J", 39: "'", 40: "K", 41: ";", 42: "\\", 43: ",", 44: "/", 45: "N",
        46: "M", 47: ".", 48: "⇥", 49: "Space", 50: "`", 51: "⌫", 53: "⎋",
        96: "F5", 97: "F6", 98: "F7", 99: "F3", 100: "F8", 101: "F9", 103: "F11", 105: "F13", 107: "F14",
        109: "F10", 111: "F12", 113: "F15", 118: "F4", 120: "F2", 122: "F1",
        123: "←", 124: "→", 125: "↓", 126: "↑", 115: "Home", 119: "End", 116: "Page Up", 121: "Page Down",
    ]

    static func describe(_ combo: KeyCombo) -> String {
        var out = ""
        if combo.modifiers.contains(.control) { out += "⌃" }
        if combo.modifiers.contains(.option) { out += "⌥" }
        if combo.modifiers.contains(.shift) { out += "⇧" }
        if combo.modifiers.contains(.command) { out += "⌘" }
        return out + (names[combo.keyCode] ?? "按键 #\(combo.keyCode)")
    }
}

extension ScrollSmoothness {
    var title: String {
        switch self {
        case .off: return "关"
        case .low: return "低"
        case .regular: return "中"
        case .high: return "高"
        }
    }
}
