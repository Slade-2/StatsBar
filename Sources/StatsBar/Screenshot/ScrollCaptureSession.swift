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

/// One continuous capture at a time; all matching, canvas ownership and drive
/// decisions run on the utility queue. Only explicit user actions deliver an
/// image. A stationary page, ambiguity or the height cap never ends a session.
final class ScrollCaptureSession {
    enum Action { case save, pin, copy }
    enum End { case completed(CGImage, Action), cancelled, aborted(String) }
    enum Status {
        case automatic, automaticStopped, manual, limit, noOverlap
    }
    struct Update {
        let preview: CGImage?
        let width: Int
        let height: Int
        /// Native-pixel coordinates relative to the canvas top, and its content origin.
        let frameTop: Int
        let frameHeight: Int
        let canvasMinY: Int
        let status: Status
        let offset: Int?
    }
    struct Environment {
        var capture: (@escaping (CGImage?) -> Void) -> Void
        var targetIsValid: () -> Bool
        var scroll: () -> Bool
        var frameInterval: Double = 0.15
        var scrollResponseTimeout: Double = 2
    }
    var onUpdate: ((Update) -> Void)?
    var onEnd: ((End) -> Void)?
    private let queue = DispatchQueue(label: "StatsBar.scroll-capture", qos: .utility)
    private let environment: Environment
    private let stitcher = ScrollStitcher()
    private var ended = false
    private var automaticEnabled = true
    private var manualUpPaused = false
    private var automaticPosts = 0
    private var stationaryFrames = 0
    private var ambiguousFrames = 0
    private var acceptedFrameHeight = 0
    private struct Drive {
        var started: Double
        var retry: Bool
        var moved = false
    }
    private var drive: Drive?

    init(environment: Environment) { self.environment = environment }
    func start() { queue.async { self.captureNext() } }
    func finish(_ action: Action) { queue.async { self.complete(action) } }
    func cancel() { queue.async { self.end(.cancelled) } }

    private func validate() -> Bool {
        guard !ended else { return false }
        guard environment.targetIsValid() else {
            end(.aborted("目标窗口已关闭、移动或改变大小，长截图已中止")); return false
        }
        return true
    }

    private func captureNext() {
        guard validate() else { return }
        environment.capture { [weak self] image in
            guard let self else { return }
            self.queue.async { [self] in
                guard self.validate() else { return }
                guard let image else { self.end(.aborted("长截图捕获失败，请重试")); return }
                autoreleasepool { self.consume(image) }
                guard !self.ended else { return }
                self.queue.asyncAfter(deadline: .now() + self.environment.frameInterval) { [weak self] in self?.captureNext() }
            }
        }
    }

    private func consume(_ frame: CGImage) {
        let result = stitcher.append(frame)
        if let offset = result.offset {
            acceptedFrameHeight = frame.height
            ambiguousFrames = 0
            stationaryFrames = offset == 0 ? stationaryFrames + 1 : 0
            if offset < 0 {
                manualUpPaused = true; automaticEnabled = false; drive = nil
            } else if offset > 0 { drive?.moved = true }
            if result.atLimit { automaticEnabled = false; drive = nil }
            if automaticEnabled {
                if let pending = drive {
                    if pending.moved && stationaryFrames >= 2 {
                        drive = nil; postScroll(retry: false)
                    } else if !pending.moved, stationaryFrames >= 2,
                              ProcessInfo.processInfo.systemUptime - pending.started >= environment.scrollResponseTimeout {
                        if pending.retry { stopAutomatic() }
                        else { postScroll(retry: true) }
                    }
                } else if result.addedRows > 0 || stationaryFrames >= 2 { postScroll(retry: false) }
            }
        } else {
            stationaryFrames = 0
            ambiguousFrames += 1
            // Hold the automatic driver while position is unknown. Reliable
            // recovery can resume it unless an upward motion paused it.
            if ambiguousFrames >= 3 { drive = nil }
        }
        let status: Status
        if stitcher.isAtLimit { status = .limit }
        else if ambiguousFrames >= 3 { status = .noOverlap }
        else if manualUpPaused { status = .manual }
        else { status = automaticEnabled ? .automatic : .automaticStopped }
        onUpdate?(Update(preview: result.addedRows > 0 ? stitcher.preview() : nil,
            width: stitcher.width, height: stitcher.height,
            frameTop: stitcher.anchorY - stitcher.minY, frameHeight: acceptedFrameHeight, canvasMinY: stitcher.minY,
            status: status, offset: result.offset))
    }

    private func postScroll(retry: Bool) {
        guard automaticPosts < 200, validate(), environment.scroll() else { stopAutomatic(); return }
        automaticPosts += 1
        drive = Drive(started: ProcessInfo.processInfo.systemUptime, retry: retry)
    }

    private func stopAutomatic() { automaticEnabled = false; drive = nil }

    private func complete(_ action: Action) {
        guard validate() else { return }
        guard stitcher.height > 0 else { end(.cancelled); return }
        if let image = stitcher.finish() { end(.completed(image, action)) }
        else { end(.aborted("无法合成长截图，请重试")) }
    }

    private func end(_ result: End) {
        guard !ended else { return }
        ended = true
        stitcher.clear(); drive = nil
        let callback = onEnd
        onEnd = nil; onUpdate = nil
        callback?(result)
    }
}
