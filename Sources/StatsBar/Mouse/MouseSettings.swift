import Foundation
import JayceMouseCore

enum MouseEffect: String, Codable, CaseIterable {
    case none, missionControl, appExpose, showDesktop, moveLeftSpace, moveRightSpace
    case back, forward, shortcut, spacesAndMissionControl
}

struct MouseBinding: Codable, Equatable {
    var effect: MouseEffect
    var shortcut: KeyCombo?
    var keyboardModifiers: ModifierMask = []

    fileprivate var engineEffect: Effect? {
        switch effect {
        case .none: return nil
        case .missionControl: return .hotkey(.missionControl)
        case .appExpose: return .hotkey(.appExpose)
        case .showDesktop: return .hotkey(.showDesktop)
        case .moveLeftSpace: return .hotkey(.moveLeftSpace)
        case .moveRightSpace: return .hotkey(.moveRightSpace)
        case .back: return .back
        case .forward: return .forward
        case .shortcut:
            return shortcut.map { .keyboard(KeyCombo(keyCode: $0.keyCode, modifiers: $0.modifiers.intersection(.all))) }
        case .spacesAndMissionControl: return .drag(.threeFingerSwipe)
        }
    }
}

struct MouseButtonSettings: Codable, Equatable {
    var click: MouseBinding
    var hold = MouseBinding(effect: .none)
    var drag = MouseBinding(effect: .spacesAndMissionControl)

    fileprivate func remaps(button: Int) -> [Remap] {
        let bindings: [(ButtonGesture, MouseBinding)] = [(.click, click), (.hold, hold), (.drag, drag)]
        return bindings.compactMap { gesture, binding in
            guard let effect = binding.engineEffect else { return nil }
            // Directional gestures require movement from the drag engine.
            if case .drag = effect, gesture != .drag { return nil }
            return Remap(
                button: button,
                gesture: gesture,
                keyboardModifiers: binding.keyboardModifiers.intersection(.all),
                effect: effect
            )
        }
    }
}

struct MouseSettings: Codable, Equatable {
    var enabled = false
    var scrollEnabled = true
    var reverseDirection = false
    var smoothness = ScrollSmoothness.high
    var scrollPaused = false
    var buttonsEnabled = true
    var freezeCursorDuringDrag = true
    var backButton = MouseButtonSettings(click: MouseBinding(effect: .back))
    var forwardButton = MouseButtonSettings(click: MouseBinding(effect: .forward))

    private enum LegacyCodingKeys: String, CodingKey {
        case sideButtonsWerePaused = "buttonsPaused"
    }

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let defaults = MouseSettings()
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? defaults.enabled
        scrollEnabled = try container.decodeIfPresent(Bool.self, forKey: .scrollEnabled) ?? defaults.scrollEnabled
        reverseDirection = try container.decodeIfPresent(Bool.self, forKey: .reverseDirection) ?? defaults.reverseDirection
        smoothness = (try? container.decodeIfPresent(ScrollSmoothness.self, forKey: .smoothness)) ?? defaults.smoothness
        scrollPaused = try container.decodeIfPresent(Bool.self, forKey: .scrollPaused) ?? defaults.scrollPaused
        if let enabled = try container.decodeIfPresent(Bool.self, forKey: .buttonsEnabled) {
            buttonsEnabled = enabled
        } else {
            let legacy = try decoder.container(keyedBy: LegacyCodingKeys.self)
            let paused = try legacy.decodeIfPresent(Bool.self, forKey: .sideButtonsWerePaused)
            buttonsEnabled = paused.map { !$0 } ?? defaults.buttonsEnabled
        }
        freezeCursorDuringDrag = try container.decodeIfPresent(Bool.self, forKey: .freezeCursorDuringDrag) ?? defaults.freezeCursorDuringDrag
        backButton = try container.decodeIfPresent(MouseButtonSettings.self, forKey: .backButton) ?? defaults.backButton
        forwardButton = try container.decodeIfPresent(MouseButtonSettings.self, forKey: .forwardButton) ?? defaults.forwardButton
    }

    var engineConfig: AppConfig {
        var config = AppConfig()
        config.scroll.enabled = scrollEnabled
        config.scroll.smoothness = smoothness
        config.scroll.speed = .medium
        config.scroll.reverseDirection = reverseDirection
        config.scroll.trackpadSimulation = true
        config.general.scrollKillSwitch = scrollPaused
        config.general.buttonKillSwitch = !buttonsEnabled
        config.general.lockPointerDuringDrag = freezeCursorDuringDrag
        // Quartz side buttons 3 and 4 come from JayceMouse's DefaultRemaps.fiveButtons.
        config.remaps = backButton.remaps(button: 3) + forwardButton.remaps(button: 4)
        return config
    }
}
