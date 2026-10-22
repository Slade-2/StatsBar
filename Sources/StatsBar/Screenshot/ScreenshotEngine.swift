import AppKit
import ScreenCaptureKit

enum ScreenCapturePermission {
    static var isGranted: Bool { CGPreflightScreenCaptureAccess() }

    @MainActor
    static func openSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") else { return }
        NSWorkspace.shared.open(url)
    }

    @MainActor
    static func requestAndExplain() {
        // Called exactly once by a trigger, never by a settings refresh.
        _ = CGRequestScreenCaptureAccess()
        let alert = NSAlert()
        alert.messageText = "允许 StatsBar 截取屏幕选区"
        alert.informativeText = "截图需要屏幕录制权限，仅在你按下截图快捷键时读取屏幕。请在系统设置中允许 StatsBar；授权后需要退出并重新启动 StatsBar 才能生效（macOS 的行为）。"
        alert.addButton(withTitle: "打开系统设置")
        alert.addButton(withTitle: "稍后")
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { openSettings() }
    }
}

/// Display-local, top-left pixel bounds; independent of the primary display origin.
struct ScreenshotGeometry {
    let pixelRect: CGRect
    let sourceRect: CGRect
    let globalRect: CGRect

    /// A cursor denotes one native pixel, using the same display-local,
    /// top-left transform as crop rectangles, including secondary displays.
    static func pixelPoint(at point: CGPoint, screenFrame: CGRect, scale: CGFloat) -> CGPoint? {
        guard scale > 0, point.x.isFinite, point.y.isFinite,
              screenFrame.width > 0, screenFrame.height > 0 else { return nil }
        return CGPoint(x: min(max(((point.x - screenFrame.minX) * scale).rounded(.down), 0), (screenFrame.width * scale).rounded() - 1),
                       y: min(max(((screenFrame.maxY - point.y) * scale).rounded(.down), 0), (screenFrame.height * scale).rounded() - 1))
    }

    init?(selection: CGRect, screenFrame: CGRect, scale: CGFloat) {
        guard scale > 0, !selection.isNull, !selection.isInfinite else { return nil }
        let clipped = selection.standardized.intersection(screenFrame)
        guard !clipped.isNull, clipped.width >= 1, clipped.height >= 1 else { return nil }
        let x = ((clipped.minX - screenFrame.minX) * scale).rounded()
        let y = ((screenFrame.maxY - clipped.maxY) * scale).rounded()
        let maxX = min((screenFrame.width * scale).rounded(), ((clipped.maxX - screenFrame.minX) * scale).rounded())
        let maxY = min((screenFrame.height * scale).rounded(), ((screenFrame.maxY - clipped.minY) * scale).rounded())
        guard maxX > x, maxY > y else { return nil }
        pixelRect = CGRect(x: x, y: y, width: maxX - x, height: maxY - y)
        // ScreenCaptureKit sourceRect is in display-local points; output size is pixels.
        sourceRect = CGRect(x: x / scale, y: y / scale, width: (maxX - x) / scale, height: (maxY - y) / scale)
        globalRect = CGRect(x: screenFrame.minX + x / scale, y: screenFrame.maxY - maxY / scale, width: sourceRect.width, height: sourceRect.height)
    }
}

@MainActor
final class ScreenshotEngine {
    var onCapture: ((CGImage, CGRect, NSScreen) -> Void)?
    private var captureTask: Task<Void, Never>?
    private var isBusy = false
    var isCapturing: Bool { isBusy }

    func trigger() {
        guard !isBusy else { return }
        isBusy = true
        guard ScreenCapturePermission.isGranted else {
            ScreenCapturePermission.requestAndExplain()
            isBusy = false
            return
        }
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main else {
            isBusy = false
            return
        }
        // Capture before creating any overlay. This is the only screen read in
        // a session; every later selection comes from this frozen native frame.
        captureTask = Task { [weak self] in
            guard let self else { return }
            defer { self.captureTask = nil; self.isBusy = false }
            do {
                let capture = try await self.capture(rect: screen.frame, screen: screen)
                try Task.checkCancellation()
                self.onCapture?(capture.image, capture.rect, screen)
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                let alert = NSAlert()
                alert.messageText = "截图失败"
                alert.informativeText = "\(error.localizedDescription)\n请检查屏幕录制权限；若刚授权，请重启 StatsBar。"
                alert.addButton(withTitle: "好")
                NSApp.activate(ignoringOtherApps: true)
                alert.runModal()
            }
        }
    }

    func cancel() {
        captureTask?.cancel()
        // An in-flight capture retains the busy gate until its defer runs.
        if captureTask == nil { isBusy = false }
    }

    func capture(rect: CGRect, screen: NSScreen, excludingAllOwnWindows: Bool = false) async throws -> (image: CGImage, rect: CGRect) {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let geometry = ScreenshotGeometry(selection: rect, screenFrame: screen.frame, scale: screen.backingScaleFactor) else {
            throw CaptureError.displayUnavailable
        }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        try Task.checkCancellation()
        guard let display = content.displays.first(where: { $0.displayID == number.uint32Value }) else {
            throw CaptureError.displayUnavailable
        }
        // Accessories are subviews of the capture panel. Explicitly exclude
        // every own overlay/HUD/color panel as well as capturing before show;
        // static captures retain ordinary windows/pins; live scroll captures
        // exclude every own window, including pins overlapping the selection.
        let overlays = content.windows.filter {
            $0.owningApplication?.processID == ProcessInfo.processInfo.processIdentifier
                && (excludingAllOwnWindows || $0.windowLayer >= NSWindow.Level.statusBar.rawValue)
        }
        let filter = SCContentFilter(display: display, excludingWindows: overlays)
        let config = SCStreamConfiguration()
        config.sourceRect = geometry.sourceRect
        config.width = Int(geometry.pixelRect.width)
        config.height = Int(geometry.pixelRect.height)
        config.showsCursor = false
        config.scalesToFit = false
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        return (image, geometry.globalRect)
    }

    private enum CaptureError: LocalizedError {
        case displayUnavailable
        var errorDescription: String? { "选区所在显示器已断开或选区无效，请重试。" }
    }
}
