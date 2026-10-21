/*
MIT License

Copyright (c) 2025 Shotnix Contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
*/

// Adapted from OMARVII/Shotnix, PinnedWindow.swift; StatsBar v1 subset.
import AppKit

/// Reduced from Shotnix's floating, non-activating PinnedWindow.
@MainActor
final class PinnedScreenshotStore {
    static let limit = 10
    var saveDirectory = "~/Pictures"
    private(set) var windows: [PinnedWindow] = []

    @discardableResult
    func pin(_ image: ScreenshotImage, at rect: CGRect, on screen: NSScreen) -> Bool {
        guard windows.count < Self.limit else { return false }
        let window = PinnedWindow(image: image, at: rect, on: screen, saveDirectory: { [weak self] in self?.saveDirectory ?? "~/Pictures" })
        window.onClose = { [weak self, weak window] in
            self?.windows.removeAll { $0 === window }
        }
        windows.append(window)
        window.orderFrontRegardless()
        return true
    }

    func closeAll() {
        for window in windows { window.close() }
    }
}

@MainActor
final class PinnedWindow: NSPanel {
    var onClose: (() -> Void)?
    private let imageView: DraggablePinnedImageView
    private var outputTask: Task<Void, Never>?
    private let saveDirectory: () -> String
    private var hud: ScreenshotHUD?

    init(image: ScreenshotImage, at rect: CGRect, on screen: NSScreen, saveDirectory: @escaping () -> String = { "~/Pictures" }) {
        self.saveDirectory = saveDirectory
        let visible = screen.visibleFrame
        let scale = min(1, min(visible.width / image.pointSize.width, visible.height / image.pointSize.height))
        let size = CGSize(width: image.pointSize.width * scale, height: image.pointSize.height * scale)
        imageView = DraggablePinnedImageView(image: image, size: size)
        super.init(
            contentRect: ScreenshotWindowLayout.clamped(CGRect(origin: rect.origin, size: size), to: visible),
            styleMask: [.borderless, .resizable, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        level = .floating
        isMovableByWindowBackground = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        aspectRatio = image.pointSize
        contentMinSize = CGSize(width: min(40, size.width), height: min(40, size.height))
        imageView.autoresizingMask = [.width, .height]
        imageView.setAccessibilityLabel("钉图")
        imageView.setAccessibilityHelp("拖动移动；拖动边角等比缩放；右键复制、保存或关闭。")
        contentView = imageView
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) { close() }

    override func keyDown(with event: NSEvent) {
        if HotkeyConfig.isCancelKey(event.keyCode) { close(); return }
        super.keyDown(with: event)
    }

    @objc func copy(_ sender: Any?) { copyImage() }

    override func rightMouseDown(with event: NSEvent) {
        let menu = NSMenu()
        for (title, selector) in [
            ("复制", #selector(copyImage)),
            ("保存", #selector(saveImage)),
            ("关闭", #selector(closePin))
        ] {
            let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
            item.target = self
            menu.addItem(item)
        }
        NSMenu.popUpContextMenu(menu, with: event, for: imageView)
    }

    @objc private func copyImage() { export(save: false) }
    @objc private func saveImage() { export(save: true) }
    @objc private func closePin() { close() }

    private func export(save: Bool) {
        guard outputTask == nil, let image = imageView.image else { return }
        let directory = saveDirectory()
        outputTask = Task { [weak self] in
            defer { self?.outputTask = nil }
            do {
                if save {
                    let url = try await ScreenshotOutput.save(image, directory: directory)
                    guard let self, !Task.isCancelled, let screen = self.screen ?? NSScreen.main else { return }
                    self.hud?.close()
                    self.hud = ScreenshotHUD(message: "已保存至 \(url.deletingLastPathComponent().path)", on: screen)
                    self.hud?.show()
                }
                else { try await ScreenshotOutput.copy(image) }
            } catch {
                guard let self, self.isVisible, !Task.isCancelled else { return }
                let alert = NSAlert()
                alert.messageText = save ? "保存失败" : "复制失败"
                alert.informativeText = error.localizedDescription
                alert.beginSheetModal(for: self, completionHandler: nil)
            }
        }
    }

    override func close() {
        outputTask?.cancel()
        outputTask = nil
        hud?.close(); hud = nil
        imageView.image = nil
        contentView = nil
        orderOut(nil)
        let callback = onClose
        onClose = nil
        super.close()
        callback?()
    }
}

/// Like Shotnix's NSImageView subclass, drags pass to the window. Drawing uses
/// the original CGImage directly; resizing only changes this view's bounds.
@MainActor
private final class DraggablePinnedImageView: NSView {
    var image: ScreenshotImage?

    init(image: ScreenshotImage, size: CGSize) {
        self.image = image
        super.init(frame: CGRect(origin: .zero, size: size))
    }

    required init?(coder: NSCoder) { nil }
    override var mouseDownCanMoveWindow: Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        window?.performDrag(with: event)
    }

    override func rightMouseDown(with event: NSEvent) { window?.rightMouseDown(with: event) }

    override func draw(_ dirtyRect: NSRect) {
        guard let image, let context = NSGraphicsContext.current?.cgContext else { return }
        context.interpolationQuality = .high
        context.draw(image.cgImage, in: bounds)
    }
}
