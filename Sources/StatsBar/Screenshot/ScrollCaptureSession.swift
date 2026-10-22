import AppKit

struct ScrollCaptureTarget {
    let windowID: CGWindowID
    let pid: pid_t
    let frame: CGRect
    let point: CGPoint

    static func resolve(at point: CGPoint) -> Self? {
        let infos = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        for info in infos {
            guard let pid = info[kCGWindowOwnerPID as String] as? Int32,
                  pid != ProcessInfo.processInfo.processIdentifier,
                  !["Dock", "Window Server", "SystemUIServer", "Control Center", "Notification Center"]
                    .contains(info[kCGWindowOwnerName as String] as? String ?? ""),
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let id = info[kCGWindowNumber as String] as? UInt32,
                  let bounds = info[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: bounds), frame.contains(point) else { continue }
            return Self(windowID: id, pid: pid, frame: frame, point: point)
        }
        return nil
    }

    func isUnchanged() -> Bool {
        let infos = CGWindowListCopyWindowInfo(.optionIncludingWindow, windowID) as? [[String: Any]] ?? []
        guard let info = infos.first,
              info[kCGWindowOwnerPID as String] as? Int32 == pid,
              info[kCGWindowIsOnscreen as String] as? Bool == true,
              let bounds = info[kCGWindowBounds as String] as? NSDictionary,
              let current = CGRect(dictionaryRepresentation: bounds) else { return false }
        return current == frame
    }

    func scroll(pixels: Int, scale: CGFloat) -> Bool {
        guard CGPreflightPostEventAccess() else { return false }
        // Quartz point-delta uses logical display pixels. Convert native SCK
        // pixels once; on Retina a raw native delta would skip the overlap.
        let delta = max(1, Int32((CGFloat(pixels) / scale).rounded()))
        let localPoint = CGPoint(x: point.x - frame.minX,
            y: CGDisplayBounds(CGMainDisplayID()).height - (point.y - frame.minY))
        guard let hover = NSEvent.mouseEvent(with: .mouseMoved, location: localPoint, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: Int(windowID), context: nil,
            eventNumber: 0, clickCount: 0, pressure: 0)?.cgEvent else { return false }
        hover.postToPid(pid)
        Thread.sleep(forTimeInterval: 0.1)
        for (amount, phase) in [(-1, CGScrollPhase.began), (1 - delta, CGScrollPhase.changed), (0, CGScrollPhase.ended)] {
            // postToPid bypasses WindowServer routing. Seed the public NSEvent
            // windowNumber before bridging, otherwise AppKit receives winNum=0
            // even when CGEvent's window-under-pointer fields are populated.
            guard let seed = NSEvent.mouseEvent(with: .mouseMoved, location: localPoint, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: Int(windowID), context: nil,
                eventNumber: 0, clickCount: 0, pressure: 0)?.cgEvent,
                let wheel = CGEvent(scrollWheelEvent2Source: nil, units: .pixel,
                    wheelCount: 1, wheel1: amount, wheel2: 0, wheel3: 0) else { return false }
            let event = seed
            event.type = .scrollWheel
            for field: CGEventField in [.scrollWheelEventDeltaAxis1, .scrollWheelEventPointDeltaAxis1, .scrollWheelEventFixedPtDeltaAxis1] {
                event.setDoubleValueField(field, value: wheel.getDoubleValueField(field))
            }
            event.setIntegerValueField(.mouseEventWindowUnderMousePointer, value: Int64(windowID))
            event.setIntegerValueField(.mouseEventWindowUnderMousePointerThatCanHandleThisEvent, value: Int64(windowID))
            event.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            event.setIntegerValueField(.scrollWheelEventScrollPhase, value: Int64(phase.rawValue))
            event.postToPid(pid)
        }
        return true
    }

}

/// All transitions, matching and strip ownership are confined to this utility
/// queue. Capture is asynchronous; completion returns to the queue, so user
/// cancellation remains responsive even while ScreenCaptureKit is in flight.
final class ScrollCaptureSession {
    enum End { case completed(CGImage, String?), cancelled, aborted(String) }
    struct Environment {
        var capture: (@escaping (CGImage?) -> Void) -> Void
        var targetIsValid: () -> Bool
        var scroll: () -> Bool
        var probeInterval: Double = 0.1
        var settleTimeout: Double = 2
    }
    var onUpdate: ((CGImage?, Int, Bool) -> Void)?
    var onEnd: ((End) -> Void)?
    private let queue = DispatchQueue(label: "StatsBar.scroll-capture", qos: .utility)
    private let environment: Environment
    private let stitcher = ScrollStitcher()
    private enum State { case ready, capturing, settling, paused, ended }
    private var state = State.ready
    private var iteration = 0
    private var retried = false
    private var probe: ScrollGrayFrame?
    private var settleStart = 0.0
    private var identicalProbes = 0

    init(environment: Environment) { self.environment = environment }
    func start() { queue.async { self.captureFormal() } }
    func finish() { queue.async { self.complete() } }
    func cancel() { queue.async { self.end(.cancelled) } }

    private func validate() -> Bool {
        guard state != .ended else { return false }
        guard environment.targetIsValid() else {
            end(.aborted("目标窗口已关闭、移动或改变大小，长截图已中止")); return false
        }
        return true
    }

    private func capture(_ consume: @escaping (CGImage) -> Void) {
        guard validate() else { return }
        environment.capture { [weak self] image in
            guard let self else { return }
            self.queue.async {
                guard self.validate() else { return }
                guard let image else { self.end(.aborted("长截图捕获失败，请重试")); return }
                autoreleasepool { consume(image) }
            }
        }
    }

    private func captureFormal() {
        guard state != .ended else { return }
        state = .capturing
        capture { [weak self] frame in self?.consume(frame) }
    }

    private func consume(_ frame: CGImage) {
        switch stitcher.append(frame) {
        case .ambiguous:
            if !retried { retried = true; beginSettling() }
            else { pause() }
            return
        case .bottom: complete(); return
        case .limit: complete(message: "长截图已达 30000 px 上限"); return
        case .appended:
            retried = false
            onUpdate?(stitcher.preview(), stitcher.height, false)
        }
        iteration += 1
        guard iteration < 200, validate() else {
            if state != .ended { pause() }
            return
        }
        guard environment.scroll() else { pause(); return }
        beginSettling()
    }

    private func beginSettling() {
        state = .settling
        probe = nil; identicalProbes = 0
        settleStart = ProcessInfo.processInfo.systemUptime
        scheduleProbe()
    }

    private func scheduleProbe() {
        queue.asyncAfter(deadline: .now() + environment.probeInterval) { [weak self] in
            guard let self, self.state == .settling else { return }
            self.capture { [weak self] frame in
                guard let self, self.state == .settling else { return }
                let current = ScrollGrayFrame(frame)
                if let current, let previous = self.probe, current.isIdentical(to: previous) { self.identicalProbes += 1 }
                else { self.identicalProbes = 0 }
                self.probe = current
                if self.identicalProbes >= 1 || ProcessInfo.processInfo.systemUptime - self.settleStart >= self.environment.settleTimeout {
                    self.probe = nil
                    self.captureFormal()
                } else { self.scheduleProbe() }
            }
        }
    }

    private func pause() {
        state = .paused; probe = nil
        onUpdate?(stitcher.preview(), stitcher.height, true)
        // Keep checking the anchor while the user chooses finish/cancel.
        queue.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, self.state == .paused, self.validate() else { return }
            self.monitorPausedTarget()
        }
    }

    private func monitorPausedTarget() {
        queue.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self, self.state == .paused, self.validate() else { return }
            self.monitorPausedTarget()
        }
    }

    private func complete(message: String? = nil) {
        guard validate() else { return }
        guard stitcher.height > 0 else { end(.cancelled); return }
        if let image = stitcher.finish() { end(.completed(image, message)) }
        else { end(.aborted("无法合成长截图，请重试")) }
    }

    private func end(_ result: End) {
        guard state != .ended else { return }
        state = .ended
        stitcher.clear(); probe = nil
        let callback = onEnd
        onEnd = nil; onUpdate = nil
        callback?(result)
    }
}
