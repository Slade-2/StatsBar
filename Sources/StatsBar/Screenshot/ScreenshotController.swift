import AppKit

@MainActor
final class ScreenshotController {
    private let engine = ScreenshotEngine()
    private let pins = PinnedScreenshotStore()
    private var quickAccess: QuickAccessOverlay?
    private var annotationEditor: AnnotationWindowController?
    private var isCancelling = false

    init() {
        engine.onCapture = { [weak self] image, rect, screen in
            guard let self else { return }
            let asset = ScreenshotImage(cgImage: image, pointSize: rect.size)
            self.showQuickAccess(asset, rect: rect, screen: screen)
        }
    }

    func trigger() {
        if let annotationEditor {
            annotationEditor.present()
            return
        }
        quickAccess?.close()
        engine.trigger()
    }

    func cancelCapture() {
        isCancelling = true
        defer { isCancelling = false }
        engine.cancel()
        quickAccess?.close()
        annotationEditor?.cancel()
        annotationEditor = nil
    }

    func closeAll() {
        cancelCapture()
        pins.closeAll()
    }

    private func showQuickAccess(_ image: ScreenshotImage, rect: CGRect, screen: NSScreen) {
        quickAccess?.close()
        let overlay = QuickAccessOverlay(image: image, rect: rect, screen: screen, pins: pins)
        overlay.onClose = { [weak self] in self?.quickAccess = nil }
        overlay.onAnnotate = { [weak self] image in
            self?.annotate(image, rect: rect, screen: screen)
        }
        quickAccess = overlay
        overlay.show()
    }

    private func annotate(_ image: ScreenshotImage, rect: CGRect, screen: NSScreen) {
        guard annotationEditor == nil else { annotationEditor?.present(); return }
        let editor = AnnotationWindowController(image: image, on: screen) { [weak self] result in
            guard let self else { return }
            self.annotationEditor = nil
            guard !self.isCancelling else { return }
            self.showQuickAccess(result ?? image, rect: rect, screen: screen)
        }
        annotationEditor = editor
        editor.present()
    }
}
