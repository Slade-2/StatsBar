import AppKit

@MainActor
final class ScreenshotController {
    private let engine = ScreenshotEngine()
    private let pins = PinnedScreenshotStore()
    private var quickAccess: QuickAccessOverlay?

    init() {
        engine.onCapture = { [weak self] image, rect, screen in
            guard let self else { return }
            let asset = ScreenshotImage(cgImage: image, pointSize: rect.size)
            let overlay = QuickAccessOverlay(image: asset, rect: rect, screen: screen, pins: self.pins)
            overlay.onClose = { [weak self] in self?.quickAccess = nil }
            self.quickAccess = overlay
            overlay.show()
        }
    }

    func trigger() {
        quickAccess?.close()
        engine.trigger()
    }

    func cancelCapture() {
        engine.cancel()
        quickAccess?.close()
    }

    func closeAll() {
        cancelCapture()
        pins.closeAll()
    }
}
