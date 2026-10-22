import AppKit

@MainActor
final class ScreenshotController {
    private let engine = ScreenshotEngine()
    private let pins = PinnedScreenshotStore()
    private var session: AreaSelectionWindow?
    private var scrollSession: ScrollCaptureSession?
    private var scrollPanel: ScrollCapturePanel?
    private var saveDirectory = "~/Pictures"
    private var pinHotkey = "⌥⌘P"
    private var hud: ScreenshotHUD?
    private var outputTask: Task<Void, Never>?

    init() {
        engine.onCapture = { [weak self] image, rect, screen in
            guard let self else { return }
            let asset = ScreenshotImage(cgImage: image, pointSize: rect.size)
            let window = AreaSelectionWindow(frozen: asset, screenFrame: rect, pinHotkey: self.pinHotkey)
            window.onAction = { [weak self] action in self?.perform(action, on: screen) }
            window.onClose = { [weak self] in
                self?.session = nil
                self?.outputTask?.cancel()
            }
            self.session = window
            window.show()
        }
    }

    func configure(saveDirectory: String, pinHotkey: String = "⌥⌘P") {
        self.pinHotkey = pinHotkey
        session?.selectionView?.shortcutCard.pinHotkey = pinHotkey
        self.saveDirectory = saveDirectory
        pins.saveDirectory = saveDirectory
    }

    func pin() {
        if scrollSession != nil { return }
        if let session {
            guard session.captureRect != nil else { session.selectionView?.showMessage("请先选择截图区域"); return }
            if let screen = session.screen ?? NSScreen.main { perform(.pin, on: screen) }
            return
        }
        guard let screen = NSScreen.main else { return }
        guard !engine.isCapturing else { showHUD("请先选择截图区域", on: screen); return }
        guard pins.windows.count < PinnedScreenshotStore.limit else { showHUD("钉图已达上限（10 张）", on: screen); return }
        guard let image = ScreenshotImage.fromPasteboard(scale: screen.backingScaleFactor) else {
            showHUD("剪贴板没有图片", on: screen); return
        }
        let visible = screen.visibleFrame
        let rect = CGRect(x: visible.midX - min(image.pointSize.width, visible.width) / 2,
                          y: visible.midY - min(image.pointSize.height, visible.height) / 2,
                          width: image.pointSize.width, height: image.pointSize.height)
        pins.pin(image, at: rect, on: screen, source: "clipboard")
    }

    private func showHUD(_ message: String, on screen: NSScreen) {
        hud?.close(); hud = ScreenshotHUD(message: message, on: screen); hud?.show()
    }

    func trigger() {
        guard scrollSession == nil, outputTask == nil else { return }
        if let session { session.show(); return }
        engine.trigger()
    }

    func cancelCapture() {
        engine.cancel()
        scrollSession?.cancel()
        scrollSession = nil
        scrollPanel?.close(); scrollPanel = nil
        outputTask?.cancel()
        session?.cancel()
        session = nil
    }

    func closeAll() { cancelCapture(); pins.closeAll(); hud?.close(); hud = nil }

    private func perform(_ action: ScreenshotAction, on screen: NSScreen) {
        guard outputTask == nil, let window = session, let view = window.selectionView,
              let rect = window.captureRect else { return }
        if action == .scroll {
            guard view.canvas.document.objects.isEmpty, view.canvas.textEditor == nil else { return }
            startScroll(rect: rect, screen: screen, window: window)
            return
        }
        if action == .pin, pins.windows.count >= PinnedScreenshotStore.limit {
            view.showMessage("钉图已达上限（10 张）")
            return
        }
        guard let image = view.makeImage() else { view.showMessage("无法合成截图，请重试。"); return }
        if action == .pin {
            if pins.pin(image, at: rect, on: screen, source: "capture") { window.close() }
            return
        }
        view.setBusy(true)
        let directory = saveDirectory
        outputTask = Task { [weak self, weak window, weak view] in
            defer { self?.outputTask = nil }
            do {
                if action == .save {
                    let url = try await ScreenshotOutput.save(image, directory: directory)
                    guard !Task.isCancelled else { return }
                    self?.showHUD("已保存至 \(url.deletingLastPathComponent().path)", on: screen)
                }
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

    private func startScroll(rect: CGRect, screen: NSScreen, window: AreaSelectionWindow) {
        let primaryTop = NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY
        let point = CGPoint(x: rect.midX, y: primaryTop - rect.midY)
        guard let target = ScrollCaptureTarget.resolve(at: point) else {
            showHUD("未找到选区下的目标窗口", on: screen); return
        }
        guard CGPreflightPostEventAccess() else {
            showHUD("长截图需要辅助功能权限，请在系统设置中允许 StatsBar", on: screen); return
        }
        guard let geometry = ScreenshotGeometry(selection: rect, screenFrame: screen.frame, scale: screen.backingScaleFactor) else { return }
        window.close()
        let panel = ScrollCapturePanel(rect: geometry.globalRect, screen: screen)
        let capture = ScrollCaptureSession(environment: .init(capture: { [weak self] reply in
            Task { @MainActor [weak self] in
                guard let self else { reply(nil); return }
                let result = try? await self.engine.capture(rect: geometry.globalRect, screen: screen, excludingAllOwnWindows: true)
                reply(result?.image)
            }
        }, targetIsValid: { target.isUnchanged() }, scroll: {
            target.scroll(pixels: max(1, Int(geometry.pixelRect.height * 0.75)), scale: screen.backingScaleFactor)
        }))
        capture.onUpdate = { [weak self, weak capture] update in
            Task { @MainActor [weak self, weak capture] in
                guard let self, let capture, self.scrollSession === capture else { return }
                if let notice = self.scrollPanel?.update(update) { self.showHUD(notice, on: screen) }
            }
        }
        capture.onEnd = { [weak self, weak capture] result in
            Task { @MainActor [weak self, weak capture] in
                guard let self, let capture, self.scrollSession === capture else { return }
                self.scrollPanel?.close(); self.scrollPanel = nil; self.scrollSession = nil
                switch result {
                case .cancelled: break
                case .aborted(let message): self.showHUD(message, on: screen)
                case .completed(let image, let action):
                    self.deliverScroll(image, action: action, rect: geometry.globalRect, screen: screen)
                }
            }
        }
        panel.onAction = { [weak self, weak capture] action in
            self?.scrollPanel?.close(); self?.scrollPanel = nil
            capture?.finish(action)
        }
        panel.onCancel = { [weak capture] in capture?.cancel() }
        scrollSession = capture; scrollPanel = panel
        panel.show(); capture.start()
    }

    func deliverScroll(_ image: CGImage, action: ScrollCaptureSession.Action, rect: CGRect, screen: NSScreen) {
        let asset = ScreenshotImage(cgImage: image, pointSize: CGSize(width: CGFloat(image.width) / screen.backingScaleFactor,
            height: CGFloat(image.height) / screen.backingScaleFactor))
        if action == .pin, pins.pin(asset, at: rect, on: screen, source: "scroll") { return }
        let directory = saveDirectory
        outputTask = Task { [weak self] in
            defer { self?.outputTask = nil }
            do {
                if action == .copy { try await ScreenshotOutput.copy(asset) }
                else {
                    let url = try await ScreenshotOutput.save(asset, directory: directory)
                    let prefix = action == .pin ? "钉图已满，长截图已保存：" : "长截图已保存："
                    self?.showHUD(prefix + url.lastPathComponent, on: screen)
                }
            } catch { self?.showHUD(error.localizedDescription, on: screen) }
        }
    }

}
