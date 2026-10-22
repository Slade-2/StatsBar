import AppKit
import ApplicationServices

/// AX is optional: window detection never prompts for a new permission.
enum ElementCapturePermission {
    static var isGranted: Bool { AXIsProcessTrusted() }

    @MainActor static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// Frozen window geometry and the conversion shared by the asynchronous AX query.
struct CaptureCandidateWindow {
    let rect: CGRect
    let pid: pid_t
}

struct CaptureCandidateGeometry {
    let screenFrame: CGRect
    let primaryTop: CGFloat
    var bounds: CGRect { CGRect(origin: .zero, size: screenFrame.size) }

    func local(_ quartz: CGRect) -> CGRect {
        CGRect(x: quartz.minX - screenFrame.minX,
               y: quartz.minY + screenFrame.maxY - primaryTop,
               width: quartz.width, height: quartz.height)
    }

    func quartz(_ local: CGPoint) -> CGPoint {
        CGPoint(x: screenFrame.minX + local.x, y: primaryTop - screenFrame.maxY + local.y)
    }

    func levels(_ rects: [CGRect], window: CGRect, point: CGPoint) -> [CGRect] {
        var levels: [CGRect] = []
        for rect in rects + [window] {
            let clipped = rect.intersection(window).intersection(bounds)
            guard !clipped.isNull, clipped.width >= 2, clipped.height >= 2, clipped.contains(point) else { continue }
            if let previous = levels.last {
                guard clipped != previous, clipped.insetBy(dx: -1, dy: -1).contains(previous),
                      clipped.width * clipped.height > previous.width * previous.height else { continue }
            }
            levels.append(clipped)
        }
        return levels
    }
}

/// At most one AX query in flight and one latest pending pointer. Work is issued
/// only by mouse movement, with a 100ms throttle; generations discard stale UI.
@MainActor
final class CaptureCandidateDetector {
    var onCandidates: (([CGRect]) -> Void)?
    private let geometry: CaptureCandidateGeometry
    private let windows: [CaptureCandidateWindow]
    private let queue = DispatchQueue(label: "StatsBar.capture-element", qos: .userInitiated)
    private var generation = 0
    private var pending: (generation: Int, point: CGPoint, window: CaptureCandidateWindow)?
    private var inFlight = false
    private var scheduled: DispatchWorkItem?
    private var lastQuery = -Double.infinity
    private var stopped = false

    init(screenFrame: CGRect) {
        geometry = CaptureCandidateGeometry(screenFrame: screenFrame, primaryTop: NSScreen.screens.first?.frame.maxY ?? screenFrame.maxY)
        // Snapshot before the overlay is ordered in: the frozen image, rather
        // than later live window movement, defines this session's candidates.
        let infos = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        windows = infos.compactMap { info in
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  (info[kCGWindowAlpha as String] as? Double ?? 1) > 0,
                  let pid = info[kCGWindowOwnerPID as String] as? Int32,
                  let dictionary = info[kCGWindowBounds as String] as? NSDictionary,
                  let rect = CGRect(dictionaryRepresentation: dictionary), rect.width >= 50, rect.height >= 40,
                  !["Dock", "SystemUIServer", "Window Server", "Control Center", "Notification Center"]
                    .contains(info[kCGWindowOwnerName as String] as? String ?? "") else { return nil }
            return CaptureCandidateWindow(rect: rect, pid: pid)
        }
    }

    func hover(at point: CGPoint) {
        guard !stopped else { return }
        generation += 1
        scheduled?.cancel(); scheduled = nil; pending = nil
        guard let window = windows.first(where: { geometry.local($0.rect).contains(point) }) else {
            onCandidates?([]); return
        }
        let local = geometry.local(window.rect)
        onCandidates?(geometry.levels([], window: local, point: point))
        guard ElementCapturePermission.isGranted, window.pid != ProcessInfo.processInfo.processIdentifier else { return }
        pending = (generation, point, window)
        scheduleQuery()
    }

    private func scheduleQuery() {
        guard !inFlight, scheduled == nil, pending != nil, !stopped else { return }
        let delay = max(0, 0.1 - (ProcessInfo.processInfo.systemUptime - lastQuery))
        let work = DispatchWorkItem { [weak self] in self?.startQuery() }
        scheduled = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func startQuery() {
        scheduled = nil
        guard !inFlight, let request = pending, !stopped else { return }
        pending = nil; inFlight = true
        lastQuery = ProcessInfo.processInfo.systemUptime
        let geometry = geometry
        queue.async { [weak self] in
            let levels = Self.query(window: request.window, point: request.point, geometry: geometry)
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.inFlight = false
                if !self.stopped, request.generation == self.generation { self.onCandidates?(levels) }
                self.scheduleQuery()
            }
        }
    }

    nonisolated private static func query(window: CaptureCandidateWindow, point: CGPoint, geometry: CaptureCandidateGeometry) -> [CGRect] {
        let localWindow = geometry.local(window.rect)
        let fallback = geometry.levels([], window: localWindow, point: point)
        let app = AXUIElementCreateApplication(window.pid)
        AXUIElementSetMessagingTimeout(app, 0.08)
        let quartzPoint = geometry.quartz(point)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(quartzPoint.x), Float(quartzPoint.y), &hit) == .success,
              var element = hit else { return fallback }
        var rects: [CGRect] = []
        var reachedWindow = false
        let deadline = ProcessInfo.processInfo.systemUptime + 0.35
        for _ in 0..<64 {
            guard ProcessInfo.processInfo.systemUptime < deadline else { return fallback }
            AXUIElementSetMessagingTimeout(element, 0.08)
            var position: CFTypeRef?; var size: CFTypeRef?; var role: CFTypeRef?
            AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &position)
            AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &size)
            AXUIElementCopyAttributeValue(element, kAXRoleAttribute as CFString, &role)
            if let position, let size, CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() {
                var origin = CGPoint.zero; var dimensions = CGSize.zero
                if AXValueGetValue(position as! AXValue, .cgPoint, &origin), AXValueGetValue(size as! AXValue, .cgSize, &dimensions) {
                    let rect = CGRect(origin: origin, size: dimensions)
                    if role as? String == kAXWindowRole {
                        // AX is live. Discard the hierarchy when its window has
                        // moved since the freeze instead of suggesting wrong pixels.
                        guard abs(rect.minX - window.rect.minX) < 2, abs(rect.minY - window.rect.minY) < 2,
                              abs(rect.width - window.rect.width) < 2, abs(rect.height - window.rect.height) < 2 else { return fallback }
                        reachedWindow = true
                    }
                    rects.append(geometry.local(rect))
                }
            }
            if reachedWindow { break }
            var parent: CFTypeRef?
            guard AXUIElementCopyAttributeValue(element, kAXParentAttribute as CFString, &parent) == .success,
                  let parent, CFGetTypeID(parent) == AXUIElementGetTypeID(), !CFEqual(element, parent) else { break }
            element = (parent as! AXUIElement)
        }
        return reachedWindow ? geometry.levels(rects, window: localWindow, point: point) : fallback
    }

    func invalidate() {
        generation += 1; pending = nil
        scheduled?.cancel(); scheduled = nil
    }

    func cancel() { invalidate(); stopped = true; onCandidates = nil }
}
