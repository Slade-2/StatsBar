import AppKit
import JayceMouseCore
import OSLog

/// Smooth-scroll animation driven by a run-loop timer on the tap thread.
final class ScrollSynth {
    private enum Phase { case idle, gesture, momentum }

    private var settings = ScrollSettings()
    private var flags: CGEventFlags = []
    private var vertical = ScrollAnimator(timeConstant: 0.3)
    private var horizontal = ScrollAnimator(timeConstant: 0.3)
    private var verticalQuantizer = PixelQuantizer()
    private var horizontalQuantizer = PixelQuantizer()
    private var lastTick: [Bool: TimeInterval] = [:]
    private var phase = Phase.idle
    private var momentumStarted = false
    private var lastInput: TimeInterval = 0
    private var lastFrame: TimeInterval = 0
    private var timer: CFRunLoopTimer?

    /// How long after the last wheel tick the "finger" is considered still on the trackpad.
    private let gestureHold = 0.06

    func configure(_ new: ScrollSettings) {
        if settings.reverseDirection != new.reverseDirection {
            vertical.reverse()
            horizontal.reverse()
            verticalQuantizer.reset()
            horizontalQuantizer.reset()
        }
        settings = new
        vertical.timeConstant = new.smoothness.timeConstant
        horizontal.timeConstant = new.smoothness.timeConstant
    }

    func addTicks(_ ticks: Double, horizontalAxis: Bool, flags: CGEventFlags, now: TimeInterval) {
        guard ticks != 0 else { return }
        if flags != self.flags {
            cancel()
            self.flags = flags
        }
        let interval = now - (lastTick[horizontalAxis] ?? 0)
        lastTick[horizontalAxis] = now
        var pixels = ScrollAcceleration.tickPixels(speed: settings.speed, interval: interval, precise: false, quick: false)
        pixels *= abs(ticks)
        let direction: Double = (ticks > 0 ? 1 : -1) * (settings.reverseDirection ? -1 : 1)
        let impulse = pixels * direction

        // Reversing direction must take effect at once instead of fighting the glide in flight.
        if horizontalAxis {
            if horizontal.currentVelocity * impulse < 0 { horizontal.cancel() }
            horizontal.addImpulse(impulse)
        } else {
            if vertical.currentVelocity * impulse < 0 { vertical.cancel() }
            vertical.addImpulse(impulse)
        }
        lastInput = now
        if phase == .momentum { endMomentum() }
        startTimerIfNeeded(now: now)
    }

    func cancel() {
        vertical.cancel()
        horizontal.cancel()
        lastTick.removeAll()
        finish()
        stopTimer()
    }

    private func startTimerIfNeeded(now: TimeInterval) {
        guard timer == nil else { return }
        lastFrame = now
        let t = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent(), 1.0 / 120.0, 0, 0) { [weak self] _ in
            self?.frame()
        }
        CFRunLoopAddTimer(CFRunLoopGetCurrent(), t, .commonModes)
        timer = t
    }

    private func stopTimer() {
        if let timer { CFRunLoopTimerInvalidate(timer) }
        timer = nil
    }

    private func frame() {
        let now = ProcessInfo.processInfo.systemUptime
        let dt = min(max(now - lastFrame, 0.001), 0.05)
        lastFrame = now

        let v = verticalQuantizer.quantize(vertical.step(dt: dt))
        let h = horizontalQuantizer.quantize(horizontal.step(dt: dt))
        let moving = vertical.isActive || horizontal.isActive

        if settings.trackpadSimulation {
            let touching = now - lastInput < gestureHold
            if touching {
                if v != 0 || h != 0 {
                    Synth.postScroll(vertical: v, horizontal: h, phase: phase == .gesture ? Synth.phaseChanged : Synth.phaseBegan, flags: flags)
                    phase = .gesture
                }
            } else {
                if phase == .gesture {
                    Synth.postScroll(vertical: 0, horizontal: 0, phase: Synth.phaseEnded, flags: flags)
                    phase = .momentum
                    momentumStarted = false
                }
                if v != 0 || h != 0 {
                    // The glide after the "finger" lifts is momentum, so apps stop it at the edge instead of stretching.
                    Synth.postScroll(vertical: v, horizontal: h, phase: nil, momentum: momentumStarted ? Synth.phaseChanged : Synth.phaseBegan, flags: flags)
                    momentumStarted = true
                    phase = .momentum
                }
            }
        } else if v != 0 || h != 0 {
            Synth.postScroll(vertical: v, horizontal: h, phase: nil, flags: flags)
        }

        if !moving {
            finish()
            stopTimer()
        }
    }

    private func endMomentum() {
        if momentumStarted { Synth.postScroll(vertical: 0, horizontal: 0, phase: nil, momentum: Synth.momentumEnded, flags: flags) }
        momentumStarted = false
        phase = .idle
    }

    private func finish() {
        if settings.trackpadSimulation {
            switch phase {
            case .gesture: Synth.postScroll(vertical: 0, horizontal: 0, phase: Synth.phaseEnded, flags: flags)
            case .momentum: endMomentum()
            case .idle: break
            }
        }
        phase = .idle
        momentumStarted = false
        verticalQuantizer.reset()
        horizontalQuantizer.reset()
    }
}

/// The app manages the tap on the main thread. Event state stays on the tap thread while it runs.
final class InputEngine {
    private static let log = Logger(subsystem: "com.example.StatsBar", category: "Mouse")

    private let buttons = ButtonEngine()
    private let scroll = ScrollSynth()
    private let drag = DragSynth()
    private var config = AppConfig()
    private var swallowedButtons: Set<Int> = []
    private var buttonLocations: [Int: CGPoint] = [:]
    private var frozenCursor: (position: CGPoint, disconnected: Bool)?
    private var port: CFMachPort?
    private var runLoop: CFRunLoop?
    private var threadDidStop: DispatchSemaphore?
    private var wakeTimer: CFRunLoopTimer?

    var isRunning: Bool {
        guard let port else { return false }
        return CFMachPortIsValid(port) && CGEvent.tapIsEnabled(tap: port)
    }

    func start() -> Bool {
        guard port == nil else { return isRunning }
        let mask: [CGEventType] = [
            .otherMouseDown, .otherMouseUp, .mouseMoved, .leftMouseDragged,
            .rightMouseDragged, .otherMouseDragged, .scrollWheel,
        ]
        let bits = mask.reduce(CGEventMask(0)) { $0 | (CGEventMask(1) << $1.rawValue) }
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let engine = Unmanaged<InputEngine>.fromOpaque(refcon).takeUnretainedValue()
            return engine.handle(type: type, event: event)
        }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: bits,
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            Self.log.error("Could not create mouse event tap")
            return false
        }
        guard let source = CFMachPortCreateRunLoopSource(nil, tap, 0) else {
            CFMachPortInvalidate(tap)
            Self.log.error("Could not create mouse event tap source")
            return false
        }

        // Keep the event loop available for teardown even if macOS invalidates the tap's source.
        var context = CFRunLoopSourceContext()
        context.perform = { _ in }
        guard let keepAlive = CFRunLoopSourceCreate(nil, 0, &context) else {
            CFMachPortInvalidate(tap)
            Self.log.error("Could not create mouse event run-loop source")
            return false
        }

        port = tap
        let ready = DispatchSemaphore(value: 0)
        let stopped = DispatchSemaphore(value: 0)
        threadDidStop = stopped
        let thread = Thread { [self] in
            let loop = CFRunLoopGetCurrent()!
            runLoop = loop
            CFRunLoopAddSource(loop, source, .commonModes)
            CFRunLoopAddSource(loop, keepAlive, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            ready.signal()
            CFRunLoopRun()
            CFRunLoopSourceInvalidate(keepAlive)
            stopped.signal()
        }
        thread.name = "StatsBar.Mouse.EventTap"
        thread.qualityOfService = .userInteractive
        thread.start()
        ready.wait()
        if isRunning {
            Self.log.info("Mouse event tap started")
            return true
        }
        stop()
        Self.log.error("Could not enable mouse event tap")
        return false
    }

    func stop() {
        guard let port, let runLoop, let threadDidStop else { return }
        onTapThread { [self] in
            // Invalidate before returning to the loop so a disable callback cannot re-enable this tap.
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
            scroll.cancel()
            resetButtons()
            swallowedButtons.removeAll()
            Synth.restoreSymbolicHotkeys()
            CFRunLoopStop(runLoop)
        }
        threadDidStop.wait()
        self.port = nil
        self.runLoop = nil
        self.threadDidStop = nil
        Self.log.info("Mouse event tap stopped")
    }

    func apply(_ new: AppConfig) {
        onTapThread { [self] in
            // A direction-only change reverses the active glide instead of discarding it.
            var previousScroll = config.scroll
            previousScroll.reverseDirection = new.scroll.reverseDirection
            if previousScroll != new.scroll || config.general.scrollKillSwitch != new.general.scrollKillSwitch {
                scroll.cancel()
            }
            if new.general.buttonKillSwitch && !config.general.buttonKillSwitch {
                resetButtons()
            } else if !new.general.lockPointerDuringDrag {
                unfreezeCursor()
            }
            config = new
            scroll.configure(new.scroll)
            buttons.setRemaps(new.remaps)
        }
    }

    private func onTapThread(_ block: @escaping () -> Void) {
        guard let runLoop else { block(); return }
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.commonModes.rawValue, block)
        CFRunLoopWakeUp(runLoop)
    }

    private func handle(type: CGEventType, event: CGEvent) -> Unmanaged<CGEvent>? {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            Self.log.notice("Mouse event tap disabled by macOS (\(type.rawValue)); re-enabling")
            scroll.cancel()
            resetButtons()
            if let port { CGEvent.tapEnable(tap: port, enable: true) }
            return Unmanaged.passUnretained(event)
        default:
            break
        }
        guard event.getIntegerValueField(.eventSourceUserData) != Synth.marker else {
            return Unmanaged.passUnretained(event)
        }

        switch type {
        case .otherMouseDown, .otherMouseUp:
            return handleButton(event: event, down: type == .otherMouseDown)
        case .mouseMoved, .leftMouseDragged, .rightMouseDragged, .otherMouseDragged:
            if !config.general.buttonKillSwitch, !swallowedButtons.isEmpty {
                if let frozenCursor, event.location != frozenCursor.position {
                    // An absolute CGEvent can move the cursor before the session tap, even while detached.
                    CGWarpMouseCursorPosition(frozenCursor.position)
                }
                let dx = event.getDoubleValueField(.mouseEventDeltaX)
                let dy = event.getDoubleValueField(.mouseEventDeltaY)
                run(buttons.pointerMoved(dx: dx, dy: dy, now: ProcessInfo.processInfo.systemUptime),
                    at: event.location)
                if frozenCursor != nil { return nil }
            }
        case .scrollWheel:
            return handleScroll(event: event)
        default:
            break
        }
        return Unmanaged.passUnretained(event)
    }

    private func handleButton(event: CGEvent, down: Bool) -> Unmanaged<CGEvent>? {
        let button = Int(event.getIntegerValueField(.mouseEventButtonNumber))
        buttonLocations.removeValue(forKey: button)
        let swallowedDown = down ? false : swallowedButtons.remove(button) != nil
        guard !config.general.buttonKillSwitch else {
            return swallowedDown ? nil : Unmanaged.passUnretained(event)
        }
        if down {
            // A release may have passed through while the tap was disabled.
            swallowedButtons.remove(button)
        }

        let now = ProcessInfo.processInfo.systemUptime
        let modifiers = ModifierMask(rawValue: event.flags.rawValue)
        let result = down
            ? buttons.buttonDown(button, flags: modifiers, now: now)
            : buttons.buttonUp(button, now: now)
        if down, result.swallow {
            swallowedButtons.insert(button)
            buttonLocations[button] = event.location
        }
        run(result.actions)
        schedule(wake: result.wake, now: now)
        return (result.swallow || swallowedDown) ? nil : Unmanaged.passUnretained(event)
    }

    private func handleScroll(event: CGEvent) -> Unmanaged<CGEvent>? {
        guard config.scroll.enabled, !config.general.scrollKillSwitch,
              event.getIntegerValueField(.scrollWheelEventIsContinuous) == 0 else {
            return Unmanaged.passUnretained(event)
        }
        func ticksOf(_ line: CGEventField, _ fixedPoint: CGEventField) -> Double {
            let whole = event.getIntegerValueField(line)
            return whole != 0 ? Double(whole) : event.getDoubleValueField(fixedPoint)
        }
        let vertical = ticksOf(.scrollWheelEventDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis1)
        let horizontal = ticksOf(.scrollWheelEventDeltaAxis2, .scrollWheelEventFixedPtDeltaAxis2)
        guard vertical != 0 || horizontal != 0 else { return Unmanaged.passUnretained(event) }

        let flags = event.flags.intersection([.maskShift, .maskControl, .maskAlternate, .maskCommand, .maskAlphaShift, .maskSecondaryFn])
        let now = ProcessInfo.processInfo.systemUptime
        scroll.addTicks(vertical, horizontalAxis: false, flags: flags, now: now)
        scroll.addTicks(horizontal, horizontalAxis: true, flags: flags, now: now)
        return nil
    }

    private func run(_ actions: [ButtonAction], at location: CGPoint? = nil) {
        for action in actions {
            switch action {
            case .perform(let effect): Synth.perform(effect)
            case .replayClick(let button, let count): Synth.replayClick(button: button, count: count)
            case .dragBegin(let effect, let button):
                if config.general.lockPointerDuringDrag, let position = buttonLocations[button] {
                    freezeCursor(at: position)
                }
                drag.begin(effect, at: frozenCursor?.position ?? location ?? Synth.pointerLocation)
            case .dragMove(let dx, let dy): drag.move(dx: dx, dy: dy)
            case .dragEnd:
                drag.end()
                unfreezeCursor()
            }
        }
    }

    private func resetButtons() {
        if let wakeTimer { CFRunLoopTimerInvalidate(wakeTimer) }
        wakeTimer = nil
        buttons.reset()
        buttonLocations.removeAll()
        drag.end(cancelled: true)
        unfreezeCursor()
    }

    private func freezeCursor(at position: CGPoint) {
        guard CGWarpMouseCursorPosition(position) == .success else {
            Self.log.error("Could not return cursor to the start of the side-button drag")
            return
        }
        frozenCursor = (position, CGAssociateMouseAndMouseCursorPosition(0) == .success)
    }

    private func unfreezeCursor() {
        guard let frozenCursor else { return }
        self.frozenCursor = nil
        if frozenCursor.disconnected, CGAssociateMouseAndMouseCursorPosition(1) != .success {
            Self.log.error("Could not reconnect cursor after the side-button drag")
        }
    }

    private func schedule(wake: TimeInterval?, now: TimeInterval) {
        if let wakeTimer { CFRunLoopTimerInvalidate(wakeTimer) }
        wakeTimer = nil
        guard let wake else { return }
        let fire = CFAbsoluteTimeGetCurrent() + max(wake - now, 0.001)
        let timer = CFRunLoopTimerCreateWithHandler(nil, fire, 0, 0, 0) { [weak self] _ in
            guard let self else { return }
            let t = ProcessInfo.processInfo.systemUptime
            let result = self.buttons.tick(now: t)
            self.run(result.actions)
            self.schedule(wake: result.wake, now: t)
        }
        CFRunLoopAddTimer(CFRunLoopGetCurrent(), timer, .commonModes)
        wakeTimer = timer
    }
}
