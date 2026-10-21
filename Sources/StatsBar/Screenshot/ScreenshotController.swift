import AppKit

@MainActor
final class ScreenshotController {
    private let engine = ScreenshotEngine()
    private let pins = PinnedScreenshotStore()
    private var session: AreaSelectionWindow?
    private var outputTask: Task<Void, Never>?

    init() {
        engine.onCapture = { [weak self] image, rect, screen in
            guard let self else { return }
            let asset = ScreenshotImage(cgImage: image, pointSize: rect.size)
            let window = AreaSelectionWindow(frozen: asset, screenFrame: rect)
            window.onAction = { [weak self] action in self?.perform(action, on: screen) }
            window.onClose = { [weak self] in
                self?.session = nil
                self?.outputTask?.cancel()
            }
            self.session = window
            window.show()
        }
    }

    func trigger() {
        if let session { session.show(); return }
        engine.trigger()
    }

    func cancelCapture() {
        engine.cancel()
        outputTask?.cancel()
        session?.cancel()
        session = nil
    }

    func closeAll() { cancelCapture(); pins.closeAll() }

    private func perform(_ action: ScreenshotAction, on screen: NSScreen) {
        guard outputTask == nil, let window = session, let view = window.selectionView,
              let rect = window.captureRect else { return }
        if action == .pin, pins.windows.count >= PinnedScreenshotStore.limit {
            view.showMessage("钉图已达上限（10 张）")
            return
        }
        guard let image = view.makeImage() else { view.showMessage("无法合成截图，请重试。"); return }
        if action == .pin {
            if pins.pin(image, at: rect, on: screen) { window.close() }
            return
        }
        view.setBusy(true)
        outputTask = Task { [weak self, weak window, weak view] in
            defer { self?.outputTask = nil }
            do {
                if action == .save { _ = try await ScreenshotOutput.save(image) }
                else { try await ScreenshotOutput.copy(image) }
                guard !Task.isCancelled else { return }
                window?.close()
            } catch {
                guard !Task.isCancelled else { return }
                view?.setBusy(false)
                view?.showMessage(error.localizedDescription)
            }
        }
    }
}
