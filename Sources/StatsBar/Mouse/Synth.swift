import AppKit
import JayceMouseCore

@_silgen_name("CGSGetSymbolicHotKeyValue")
private func CGSGetSymbolicHotKeyValue(_ key: Int32, _ keyEquivalent: UnsafeMutablePointer<UInt16>, _ keyCode: UnsafeMutablePointer<UInt16>, _ modifiers: UnsafeMutablePointer<UInt32>) -> Int32

@_silgen_name("CGSSetSymbolicHotKeyValue")
private func CGSSetSymbolicHotKeyValue(_ key: Int32, _ keyEquivalent: UInt16, _ keyCode: UInt16, _ modifiers: UInt32) -> Int32

@_silgen_name("CGSIsSymbolicHotKeyEnabled")
private func CGSIsSymbolicHotKeyEnabled(_ key: Int32) -> Bool

@_silgen_name("CGSSetSymbolicHotKeyEnabled")
private func CGSSetSymbolicHotKeyEnabled(_ key: Int32, _ enabled: Bool) -> Int32

enum Synth {
    /// Tags every event we post so the tap can ignore its own output.
    static let marker: Int64 = 0x4D46_4C57

    private static let source = CGEventSource(stateID: .hidSystemState)

    static var pointerLocation: CGPoint {
        CGEvent(source: nil)?.location ?? .zero
    }

    // MARK: Keys

    static func postKey(_ keyCode: UInt16, flags: ModifierMask = []) {
        guard let keyDown = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let keyUp = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else { return }
        keyDown.flags = CGEventFlags(rawValue: flags.rawValue)
        // Quartz keeps the last posted flags. Restore them on release so the next mouse press matches.
        keyUp.flags = CGEventSource.flagsState(.hidSystemState)
        for event in [keyDown, keyUp] {
            event.setIntegerValueField(.eventSourceUserData, value: marker)
            event.post(tap: .cghidEventTap)
        }
    }

    // These timers and temporary bindings are owned by the tap thread.
    private struct TemporaryHotkey {
        var timer: CFRunLoopTimer
        let restore: () -> Void
    }

    private static var temporaryHotkeys: [SymbolicHotkey: TemporaryHotkey] = [:]
    private static let fallbackKeyCodes: [SymbolicHotkey: UInt16] = [
        .missionControl: 0x40, .appExpose: 0x4F, .showDesktop: 0x50,
        .moveLeftSpace: 0x69, .moveRightSpace: 0x6B,
    ]

    static func triggerHotkey(_ hotkey: SymbolicHotkey) {
        let id = Int32(hotkey.rawValue)
        var keyEquivalent: UInt16 = 0
        var keyCode: UInt16 = 0
        var modifiers: UInt32 = 0
        guard CGSGetSymbolicHotKeyValue(id, &keyEquivalent, &keyCode, &modifiers) == 0 else { return }
        let wasEnabled = CGSIsSymbolicHotKeyEnabled(id)
        let original = (keyEquivalent, keyCode, modifiers)

        let changedValue = keyCode == 0xFFFF
        if changedValue {
            // Borrow a key only while the synthetic shortcut is in flight.
            guard let fallback = fallbackKeyCodes[hotkey],
                  CGSSetSymbolicHotKeyValue(id, 0xFFFF, fallback, 0) == 0 else { return }
            keyCode = fallback
            modifiers = 0
        }
        if !wasEnabled, CGSSetSymbolicHotKeyEnabled(id, true) != 0 {
            if changedValue { _ = CGSSetSymbolicHotKeyValue(id, original.0, original.1, original.2) }
            return
        }

        postKey(keyCode, flags: ModifierMask(rawValue: UInt64(modifiers)))

        let pending = temporaryHotkeys[hotkey]
        guard pending != nil || changedValue || !wasEnabled else { return }
        let restore = pending?.restore ?? {
            if changedValue { _ = CGSSetSymbolicHotKeyValue(id, original.0, original.1, original.2) }
            if !wasEnabled { _ = CGSSetSymbolicHotKeyEnabled(id, false) }
        }
        guard let timer = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + 0.4, 0, 0, 0, { _ in
            temporaryHotkeys.removeValue(forKey: hotkey)?.restore()
        }) else {
            if pending == nil { restore() }
            return
        }
        if let pending { CFRunLoopTimerInvalidate(pending.timer) }
        temporaryHotkeys[hotkey] = TemporaryHotkey(timer: timer, restore: restore)
        CFRunLoopAddTimer(CFRunLoopGetCurrent(), timer, .commonModes)
    }

    static func restoreSymbolicHotkeys() {
        for pending in temporaryHotkeys.values {
            CFRunLoopTimerInvalidate(pending.timer)
            pending.restore()
        }
        temporaryHotkeys.removeAll()
    }

    // MARK: Mouse

    static func replayClick(button: Int, count: Int) {
        let location = pointerLocation
        let (downType, upType, cgButton): (CGEventType, CGEventType, CGMouseButton)
        switch button {
        case 0: (downType, upType, cgButton) = (.leftMouseDown, .leftMouseUp, .left)
        case 1: (downType, upType, cgButton) = (.rightMouseDown, .rightMouseUp, .right)
        default: (downType, upType, cgButton) = (.otherMouseDown, .otherMouseUp, .center)
        }
        for i in 1...max(count, 1) {
            for type in [downType, upType] {
                guard let e = CGEvent(mouseEventSource: source, mouseType: type, mouseCursorPosition: location, mouseButton: cgButton) else { continue }
                e.setIntegerValueField(.mouseEventButtonNumber, value: Int64(button))
                e.setIntegerValueField(.mouseEventClickState, value: Int64(i))
                e.setIntegerValueField(.eventSourceUserData, value: marker)
                e.post(tap: .cghidEventTap)
            }
        }
    }

    // MARK: Scroll

    static func postScroll(vertical: Int, horizontal: Int, phase: Int64?, momentum: Int64? = nil, flags: CGEventFlags) {
        guard let e = CGEvent(
            scrollWheelEvent2Source: source,
            units: .pixel,
            wheelCount: 2,
            wheel1: Int32(vertical),
            wheel2: Int32(horizontal),
            wheel3: 0
        ) else { return }
        e.setIntegerValueField(.eventSourceUserData, value: marker)
        e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
        if let phase { e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase) }
        if let momentum { e.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum) }
        e.location = pointerLocation
        e.flags = flags
        e.post(tap: .cgSessionEventTap)
    }

    static let phaseBegan: Int64 = 1
    static let phaseChanged: Int64 = 2
    static let phaseEnded: Int64 = 4
    static let momentumEnded: Int64 = 3

    // MARK: Effects

    static func perform(_ effect: Effect) {
        switch effect {
        case .hotkey(let h): triggerHotkey(h)
        case .keyboard(let combo): postKey(combo.keyCode, flags: combo.modifiers)
        case .back: postKey(33, flags: .command)
        case .forward: postKey(30, flags: .command)
        case .smartZoom, .mouseButton, .system, .drag, .scroll: break
        }
    }
}
