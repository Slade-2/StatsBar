import CoreGraphics
import DockSwipeBridge
import Foundation
import JayceMouseCore
import OSLog

/// Runs on the event tap's run loop, including the coalescing timer.
final class DragSynth {
    private static let log = Logger(subsystem: "com.example.StatsBar", category: "Mouse")
    private static let frameInterval = 0.013

    private struct Swipe {
        let motion: DockSwipeMotion
        let axisSize: Double
        var progress: Double
        var lastDelta: Double
        var lastFrame: TimeInterval
        var pendingDelta = 0.0

        func delta(dx: Double, dy: Double) -> Double {
            (motion == .horizontal ? dx : -dy) / axisSize
        }
    }

    private var displaySize: CGSize?
    private var swipe: Swipe?
    private var frameTimer: CFRunLoopTimer?

    func begin(_ effect: Effect, at location: CGPoint) {
        guard effect == .drag(.threeFingerSwipe) else {
            Synth.perform(effect)
            return
        }
        var display = CGMainDisplayID()
        var count: UInt32 = 0
        if CGGetDisplaysWithPoint(location, 1, &display, &count) != .success || count == 0 {
            display = CGMainDisplayID()
        }
        displaySize = CGDisplayBounds(display).size
    }

    func move(dx: Double, dy: Double) {
        if var swipe {
            let delta = swipe.delta(dx: dx, dy: dy)
            guard delta != 0 else { return }
            swipe.pendingDelta += delta
            self.swipe = swipe
            scheduleFrame(after: swipe.lastFrame)
            return
        }

        // The button engine supplies the entire first movement across its drag threshold.
        guard let displaySize else { return }
        self.displaySize = nil
        let horizontal = abs(dx) >= abs(dy)
        let axisSize = horizontal ? displaySize.width : displaySize.height
        guard axisSize > 0 else { return }
        let delta = (horizontal ? dx : -dy) / axisSize
        let motion: DockSwipeMotion = horizontal ? .horizontal : .vertical
        guard post(motion, .began, progress: delta) else { return }
        swipe = Swipe(motion: motion, axisSize: axisSize, progress: delta, lastDelta: delta,
                      lastFrame: ProcessInfo.processInfo.systemUptime)
    }

    func end(cancelled: Bool = false) {
        if let frameTimer { CFRunLoopTimerInvalidate(frameTimer) }
        frameTimer = nil
        displaySize = nil
        guard let swipe else { return }
        self.swipe = nil

        // Movement queued inside the last 13 ms can travel on the terminal event.
        let progress = cancelled ? swipe.progress : swipe.progress + swipe.pendingDelta
        let lastDelta = swipe.pendingDelta == 0 ? swipe.lastDelta : swipe.pendingDelta
        let phase: DockSwipePhase = !cancelled && progress * lastDelta > 0 ? .ended : .cancelled
        post(swipe.motion, phase, progress: progress, exitSpeed: cancelled ? 0 : lastDelta * 100)
    }

    private func scheduleFrame(after lastFrame: TimeInterval) {
        guard frameTimer == nil else { return }
        let delay = max(0, lastFrame + Self.frameInterval - ProcessInfo.processInfo.systemUptime)
        let timer = CFRunLoopTimerCreateWithHandler(nil, CFAbsoluteTimeGetCurrent() + delay, 0, 0, 0) { [weak self] _ in
            self?.sendFrame()
        }
        guard let timer else { return }
        CFRunLoopAddTimer(CFRunLoopGetCurrent(), timer, .commonModes)
        frameTimer = timer
    }

    private func sendFrame() {
        frameTimer = nil
        guard var swipe, swipe.pendingDelta != 0 else { return }
        guard ProcessInfo.processInfo.systemUptime >= swipe.lastFrame + Self.frameInterval else {
            scheduleFrame(after: swipe.lastFrame)
            return
        }
        let progress = swipe.progress + swipe.pendingDelta
        guard post(swipe.motion, .changed, progress: progress) else { return }
        swipe.progress = progress
        swipe.lastDelta = swipe.pendingDelta
        swipe.pendingDelta = 0
        swipe.lastFrame = ProcessInfo.processInfo.systemUptime
        self.swipe = swipe
    }

    @discardableResult
    private func post(_ motion: DockSwipeMotion, _ phase: DockSwipePhase, progress: Double, exitSpeed: Double = 0) -> Bool {
        guard let event = DockSwipeCreateEvent(motion, phase, progress, exitSpeed) else {
            Self.log.error("Could not construct Dock swipe phase \(phase.rawValue)")
            return false
        }
        event.setIntegerValueField(.eventSourceUserData, value: Synth.marker)
        event.post(tap: .cgSessionEventTap)
        return true
    }
}
