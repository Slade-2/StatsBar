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

// Adapted from OMARVII/Shotnix, QuickAccessOverlay.swift; StatsBar screenshot subset.
import AppKit

/// Reduced from Shotnix's QuickAccessWindow: screenshot actions and one timeout.
@MainActor
final class QuickAccessOverlay: NSPanel {
    var onClose: (() -> Void)?
    var onAnnotate: ((ScreenshotImage) -> Void)?
    private var image: ScreenshotImage?
    private let captureRect: CGRect
    private let captureScreen: NSScreen
    private let pins: PinnedScreenshotStore
    private var dismissTimer: Timer?
    private var outputTask: Task<Void, Never>?
    private var buttons: [NSButton] = []
    private let messageLabel = NSTextField(labelWithString: "Esc 关闭")

    init(image: ScreenshotImage, rect: CGRect, screen: NSScreen, pins: PinnedScreenshotStore) {
        self.image = image
        captureRect = rect
        captureScreen = screen
        self.pins = pins
        let size = CGSize(width: 396, height: 74)
        let proposed = CGRect(x: rect.maxX - size.width, y: rect.minY - size.height - 10, width: size.width, height: size.height)
        super.init(
            contentRect: ScreenshotWindowLayout.clamped(proposed, to: screen.visibleFrame),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        level = .floating
        hasShadow = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let background = NSVisualEffectView(frame: CGRect(origin: .zero, size: size))
        background.material = .popover
        background.state = .active
        background.wantsLayer = true
        background.layer?.cornerRadius = 10
        background.layer?.masksToBounds = true
        let row = NSStackView()
        row.orientation = .horizontal
        row.spacing = 8
        row.distribution = .fillEqually
        row.frame = CGRect(x: 12, y: 32, width: 372, height: 30)
        for (title, symbol, selector) in [
            ("复制", "doc.on.doc", #selector(copyImage)),
            ("保存", "square.and.arrow.down", #selector(saveImage)),
            ("标注", "pencil", #selector(annotateImage)),
            ("钉图", "pin", #selector(pinImage)),
            ("关闭", "xmark", #selector(closeOverlay))
        ] {
            let button = NSButton(title: title, target: self, action: selector)
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            button.imagePosition = .imageLeading
            button.bezelStyle = .rounded
            row.addArrangedSubview(button)
            buttons.append(button)
        }
        background.addSubview(row)
        messageLabel.frame = CGRect(x: 8, y: 8, width: 380, height: 16)
        messageLabel.alignment = .center
        messageLabel.font = .systemFont(ofSize: 11)
        messageLabel.textColor = .secondaryLabelColor
        background.addSubview(messageLabel)
        contentView = background
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func show() {
        makeKeyAndOrderFront(nil)
        scheduleDismiss(after: 6)
    }

    override func cancelOperation(_ sender: Any?) { close() }
    override func keyDown(with event: NSEvent) {
        if HotkeyConfig.isCancelKey(event.keyCode) { close(); return }
        super.keyDown(with: event)
    }

    @objc private func copyImage() { export(save: false) }
    @objc private func saveImage() { export(save: true) }
    @objc private func closeOverlay() { close() }

    @objc private func annotateImage() {
        guard let image, let action = onAnnotate else { return }
        close()
        action(image)
    }

    @objc private func pinImage() {
        guard let image else { return }
        if pins.pin(image, at: captureRect, on: captureScreen) { close() }
        else { feedback("钉图已达上限（10 张）", success: false) }
    }

    private func export(save: Bool) {
        guard outputTask == nil, let image else { return }
        dismissTimer?.invalidate()
        buttons.forEach { $0.isEnabled = false }
        outputTask = Task { [weak self] in
            defer { self?.outputTask = nil }
            do {
                if save { _ = try await ScreenshotOutput.save(image) }
                else { try await ScreenshotOutput.copy(image) }
                guard !Task.isCancelled else { return }
                self?.feedback(save ? "✓ 已保存到 ~/Pictures" : "✓ 已复制", success: true)
            } catch {
                guard !Task.isCancelled else { return }
                self?.feedback(error.localizedDescription, success: false)
            }
        }
    }

    private func feedback(_ text: String, success: Bool) {
        messageLabel.stringValue = text
        messageLabel.textColor = success ? .systemGreen : .systemOrange
        if !success { buttons.forEach { $0.isEnabled = true } }
        scheduleDismiss(after: success ? 0.9 : 2)
    }

    private func scheduleDismiss(after seconds: TimeInterval) {
        dismissTimer?.invalidate()
        let timer = Timer(timeInterval: seconds, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.close() }
        }
        dismissTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    override func close() {
        dismissTimer?.invalidate()
        dismissTimer = nil
        outputTask?.cancel()
        outputTask = nil
        image = nil
        onAnnotate = nil
        buttons.removeAll()
        contentView = nil
        orderOut(nil)
        let callback = onClose
        onClose = nil
        super.close()
        callback?()
    }
}
