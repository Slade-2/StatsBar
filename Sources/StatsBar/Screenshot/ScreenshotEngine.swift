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
    private var selectionWindow: AreaSelectionWindow?
    private var captureTask: Task<Void, Never>?
    private var isBusy = false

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
        let window = AreaSelectionWindow(screen: screen) { [weak self] rect, windowID in
            guard let self else { return }
            self.selectionWindow = nil
            guard let rect else { self.isBusy = false; return }
            self.captureTask = Task { [weak self] in
                guard let self else { return }
                defer { self.captureTask = nil; self.isBusy = false }
                do {
                    // Let orderOut reach the compositor; also filter the overlay's ID below.
                    try await Task.sleep(for: .milliseconds(100))
                    let capture = try await self.capture(rect: rect, screen: screen, excluding: windowID)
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
        selectionWindow = window
        window.show()
    }

    func cancel() {
        selectionWindow?.cancel()
        selectionWindow = nil
        captureTask?.cancel()
        // An in-flight capture retains the busy gate until its defer runs.
        if captureTask == nil { isBusy = false }
    }

    private func capture(rect: CGRect, screen: NSScreen, excluding windowID: CGWindowID) async throws -> (image: CGImage, rect: CGRect) {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let geometry = ScreenshotGeometry(selection: rect, screenFrame: screen.frame, scale: screen.backingScaleFactor) else {
            throw CaptureError.displayUnavailable
        }
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
        try Task.checkCancellation()
        guard let display = content.displays.first(where: { $0.displayID == number.uint32Value }) else {
            throw CaptureError.displayUnavailable
        }
        let filter = SCContentFilter(display: display, excludingWindows: content.windows.filter { $0.windowID == windowID })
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
