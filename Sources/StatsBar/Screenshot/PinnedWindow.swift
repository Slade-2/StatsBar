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
    func pin(_ image: ScreenshotImage, at rect: CGRect, on screen: NSScreen, source: String = "unspecified") -> Bool {
        guard windows.count < Self.limit else { return false }
        let window = PinnedWindow(image: image, at: rect, on: screen, source: source, saveDirectory: { [weak self] in self?.saveDirectory ?? "~/Pictures" })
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
    private var outputIsImageCopy = false
    private var recognition: PinnedTextRecognition?
    private weak var activeTextMenu: NSMenu?
    private let saveDirectory: () -> String
    private var hud: ScreenshotHUD?
    private var wheel = ScreenshotScrollSteps()
    private var lastScrollTime: TimeInterval?
    private var wheelCenter: CGPoint?
    private var lastWheelFrame: CGRect?
    private let zoomBadge = PinnedZoomBadge()
    private var initialWidth: CGFloat = 0
    private var lastDisplayWidth: CGFloat = 0
    private var resizeObserver: NSObjectProtocol?
    private var hideZoomTask: Task<Void, Never>?

    init(image: ScreenshotImage, at rect: CGRect, on screen: NSScreen, source: String = "unspecified", saveDirectory: @escaping () -> String = { "~/Pictures" }) {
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
        acceptsMouseMovedEvents = true
        isReleasedWhenClosed = false
        animationBehavior = .none
        aspectRatio = image.pointSize
        contentMinSize = CGSize(width: min(40, size.width), height: min(40, size.height))
        imageView.autoresizingMask = [.width, .height]
        imageView.setAccessibilityLabel("钉图")
        imageView.setAccessibilityHelp("文字可拖选，⌘C复制选区、⌘A全选文字；空白处拖动移动，滚轮或拖角缩放，右键更多操作。")
        contentView = imageView
        initialWidth = frame.width
        lastDisplayWidth = frame.width
        zoomBadge.alphaValue = 0
        imageView.addSubview(zoomBadge)
        resizeObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: self, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.showZoomIfChanged() }
        }
        recognition = PinnedTextRecognition(image: image.cgImage, sourceName: source) { [weak self] content in
            guard let self, self.imageView.image != nil else { return }
            self.imageView.recognizedText = content
            self.refreshTextMenu()
            self.recognition = nil
        }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_ sender: Any?) { close() }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, handleTextShortcut(event) { return }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        handleTextShortcut(event) || super.performKeyEquivalent(with: event)
    }

    private func handleTextShortcut(_ event: NSEvent) -> Bool {
        guard event.modifierFlags.intersection([.command, .control, .option, .shift]) == .command else { return false }
        switch event.charactersIgnoringModifiers?.lowercased() {
        case "c": copy(nil); return true
        case "a": selectAll(nil); return true
        default: return false
        }
    }

    override func keyDown(with event: NSEvent) {
        if handleTextShortcut(event) { return }
        if HotkeyConfig.isCancelKey(event.keyCode) { close(); return }
        super.keyDown(with: event)
    }

    override func scrollWheel(with event: NSEvent) {
        guard imageView.image != nil, let screen = screen ?? NSScreen.main else { return }
        let visible = screen.visibleFrame
        // Match the shared control's quiet-period reset without scheduling a
        // timer: the next event starts a fresh accumulation after 300ms.
        if let lastScrollTime, event.timestamp - lastScrollTime > 0.3 || event.timestamp < lastScrollTime {
            wheel.reset(); wheelCenter = nil
        }
        if lastWheelFrame != frame { wheelCenter = nil }
        if wheelCenter == nil { wheelCenter = CGPoint(x: frame.midX, y: frame.midY) }
        lastScrollTime = event.timestamp
        let step = wheel.step(event)
        let finished = event.phase.contains(.ended) || event.phase.contains(.cancelled) || event.momentumPhase.contains(.ended)
        defer { if finished { wheel.reset(); wheelCenter = nil; lastWheelFrame = nil } }
        guard step != 0, let center = wheelCenter else { return }
        let content = contentRect(forFrameRect: frame)
        let chrome = CGSize(width: frame.width - content.width, height: frame.height - content.height)
        let basis = CGRect(x: center.x - frame.width / 2, y: center.y - frame.height / 2, width: frame.width, height: frame.height)
        let next = PinnedWindowGeometry.scaled(basis, by: pow(1.1, CGFloat(step)), aspect: aspectRatio,
            visible: visible, chrome: chrome, scale: screen.backingScaleFactor)
        setFrame(next, display: true)
        // Carry the sub-point center through one gesture so AppKit's frame
        // alignment cannot accumulate half-point drift on every event.
        wheelCenter = CGPoint(x: next.midX, y: next.midY)
        lastWheelFrame = frame
    }

    private func showZoomIfChanged() {
        guard initialWidth > 0, imageView.image != nil, frame.width != lastDisplayWidth else { return }
        lastDisplayWidth = frame.width
        zoomBadge.setPercentage(Int((frame.width / initialWidth * 100).rounded()))
        // Reset an in-flight fade as well as its delay during continuous resize.
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0
            zoomBadge.animator().alphaValue = 1
        }
        hideZoomTask?.cancel()
        hideZoomTask = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(800)) }
            catch { return }
            guard let self, !Task.isCancelled else { return }
            NSAnimationContext.runAnimationGroup({ context in
                context.duration = 0.15
                self.zoomBadge.animator().alphaValue = 0
            }, completionHandler: nil)
            self.hideZoomTask = nil
        }
    }

    @objc func copy(_ sender: Any?) {
        if imageView.selectedText != nil { copySelectedText() }
        else { copyImage() }
    }

    override func selectAll(_ sender: Any?) { imageView.selectAllText() }

    override func rightMouseDown(with event: NSEvent) {
        NSMenu.popUpContextMenu(contextMenu(), with: event, for: imageView)
    }

    private func contextMenu() -> NSMenu {
        let menu = NSMenu()
        menu.autoenablesItems = false
        for (title, selector, enabled) in [
            ("复制图片", #selector(copyImage), imageView.image != nil),
            ("拷所选文字", #selector(copySelectedText), imageView.selectedText != nil),
            ("拷贝全部文字", #selector(copyAllText), imageView.recognizedText?.lines.isEmpty == false),
            ("保存", #selector(saveImage), imageView.image != nil),
            ("关闭", #selector(closePin), true)
        ] {
            let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
            item.target = self
            item.isEnabled = enabled
            menu.addItem(item)
        }
        activeTextMenu = menu
        return menu
    }

    private func refreshTextMenu() {
        activeTextMenu?.items.first { $0.action == #selector(copySelectedText) }?.isEnabled = imageView.selectedText != nil
        activeTextMenu?.items.first { $0.action == #selector(copyAllText) }?.isEnabled = imageView.recognizedText?.lines.isEmpty == false
    }

    @objc private func copySelectedText() {
        guard let text = imageView.selectedText else { return }
        copyText(text)
    }

    @objc private func copyAllText() {
        guard let text = imageView.recognizedText?.allText, !text.isEmpty else { return }
        copyText(text)
    }

    private func copyText(_ text: String) {
        // A previous large PNG encode must not overwrite a newer text copy.
        // Keep the task gate until its defer completes; saves stay independent.
        if outputIsImageCopy { outputTask?.cancel() }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @objc private func copyImage() { export(save: false) }
    @objc private func saveImage() { export(save: true) }
    @objc private func closePin() { close() }

    private func export(save: Bool) {
        guard outputTask == nil, let image = imageView.image else { return }
        let directory = saveDirectory()
        outputIsImageCopy = !save
        outputTask = Task { [weak self] in
            defer { self?.outputTask = nil; self?.outputIsImageCopy = false }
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
        if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) }
        resizeObserver = nil
        hideZoomTask?.cancel(); hideZoomTask = nil
        activeTextMenu?.cancelTracking(); activeTextMenu = nil
        recognition?.cancel(); recognition = nil
        imageView.recognizedText = nil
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

enum PinnedWindowGeometry {
    static func scaled(_ frame: CGRect, by factor: CGFloat, aspect: CGSize, visible: CGRect,
                       chrome: CGSize = .zero, scale: CGFloat = 1) -> CGRect {
        guard aspect.width > 0, aspect.height > 0, visible.width > chrome.width, visible.height > chrome.height, scale > 0 else { return frame }
        let ratio = aspect.width / aspect.height
        let maximum = min(visible.width - chrome.width, (visible.height - chrome.height) * ratio)
        let proposed = min(max((frame.width - chrome.width) * factor, min(100, maximum)), maximum)
        let width = min(maximum, (proposed * scale).rounded() / scale)
        // Align before setFrame: a value like 440.00000000000006 otherwise
        // gets rounded UP by AppKit. Include the panel's native resize border.
        let size = CGSize(width: width + chrome.width,
                          height: min(visible.height, (width / ratio * scale).rounded() / scale + chrome.height))
        return ScreenshotWindowLayout.clamped(CGRect(x: frame.midX - size.width / 2, y: frame.midY - size.height / 2,
                                                     width: size.width, height: size.height), to: visible)
    }
}

/// Image-only areas retain Shotnix's window dragging. Text hit testing and
/// highlighting map normalized boxes into the current bounds on every use.
@MainActor
private final class DraggablePinnedImageView: NSView {
    var image: ScreenshotImage?
    var recognizedText: PinnedTextContent? {
        didSet {
            selection = nil; selectingText = false
            needsDisplay = true
            window?.invalidateCursorRects(for: self)
        }
    }
    private(set) var selection: PinnedTextSelection?
    private var selectingText = false
    private var textTracking: NSTrackingArea?
    var selectedText: String? {
        guard let selection, let text = recognizedText?.text(in: selection), !text.isEmpty else { return nil }
        return text
    }

    init(image: ScreenshotImage, size: CGSize) {
        self.image = image
        super.init(frame: CGRect(origin: .zero, size: size))
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func mouseDown(with event: NSEvent) {
        window?.makeKey()
        window?.makeFirstResponder(self)
        let point = convert(event.locationInWindow, from: nil)
        if let hit = recognizedText?.hit(at: point, in: bounds) {
            selection = PinnedTextSelection(anchor: hit, extent: hit)
            selectingText = true
            needsDisplay = true
        } else {
            selection = nil; selectingText = false; needsDisplay = true
            window?.performDrag(with: event)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard selectingText, var selection, let recognizedText else { return }
        let point = convert(event.locationInWindow, from: nil)
        if let extent = recognizedText.hit(at: point, in: bounds) ?? recognizedText.nearest(to: point, in: bounds) {
            selection.extent = extent
            self.selection = selection
            needsDisplay = true
        }
        NSCursor.iBeam.set()
    }

    override func mouseUp(with event: NSEvent) {
        if selectingText {
            mouseDragged(with: event)
            if let selection, selection.extent == selection.anchor {
                self.selection = nil
                needsDisplay = true
            }
        }
        selectingText = false
    }

    @objc func copy(_ sender: Any?) { (window as? PinnedWindow)?.copy(sender) }
    override func selectAll(_ sender: Any?) { selectAllText() }

    func selectAllText() {
        selection = recognizedText?.entireSelection
        selectingText = false
        needsDisplay = true
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        needsDisplay = true
        window?.invalidateCursorRects(for: self)
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
        for line in recognizedText?.lines ?? [] {
            for character in line.characters {
                addCursorRect(PinnedTextContent.viewRect(character.box, in: bounds), cursor: .iBeam)
            }
        }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let textTracking { removeTrackingArea(textTracking) }
        let area = NSTrackingArea(rect: .zero, options: [.activeAlways, .inVisibleRect, .mouseEnteredAndExited, .mouseMoved], owner: self)
        textTracking = area
        addTrackingArea(area)
    }

    override func mouseEntered(with event: NSEvent) { updateCursor(event) }
    override func mouseExited(with event: NSEvent) { NSCursor.arrow.set() }
    override func mouseMoved(with event: NSEvent) { updateCursor(event) }
    private func updateCursor(_ event: NSEvent) {
        let hit = recognizedText?.hit(at: convert(event.locationInWindow, from: nil), in: bounds)
        (hit == nil ? NSCursor.arrow : NSCursor.iBeam).set()
    }

    override func scrollWheel(with event: NSEvent) { window?.scrollWheel(with: event) }
    override func rightMouseDown(with event: NSEvent) { window?.rightMouseDown(with: event) }

    override func draw(_ dirtyRect: NSRect) {
        guard let image, let context = NSGraphicsContext.current?.cgContext else { return }
        context.interpolationQuality = .high
        context.saveGState()
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        context.draw(image.cgImage, in: bounds)
        context.restoreGState()
        if let selection, let recognizedText {
            let highlight = NSBezierPath()
            for rect in recognizedText.rectangles(in: selection, bounds: bounds) { highlight.appendRect(rect) }
            NSColor.selectedTextBackgroundColor.withAlphaComponent(0.35).setFill()
            highlight.fill()
        }
        // Subtle dual-tone hairline edge so white screenshots remain clearly framed over light backgrounds.
        NSColor.white.withAlphaComponent(0.28).setStroke()
        let innerEdge = NSBezierPath(rect: bounds.insetBy(dx: 1, dy: 1))
        innerEdge.lineWidth = 0.5
        innerEdge.stroke()

        NSColor.black.withAlphaComponent(0.22).setStroke()
        let outerEdge = NSBezierPath(rect: bounds.insetBy(dx: 0.25, dy: 0.25))
        outerEdge.lineWidth = 0.5
        outerEdge.stroke()
    }
}

/// Window decoration only; image export always uses the unchanged backing CGImage.
@MainActor
private final class PinnedZoomBadge: NSView {
    private let glassSurface: NSView
    private let label = NSTextField(labelWithString: "")

    init() {
        self.glassSurface = AppKitGlass.makeSurface(
            cornerRadius: 13,
            style: .regular,
            fallbackMaterial: .hudWindow
        )
        super.init(frame: .zero)
        glassSurface.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glassSurface)
        NSLayoutConstraint.activate([
            glassSurface.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassSurface.trailingAnchor.constraint(equalTo: trailingAnchor),
            glassSurface.topAnchor.constraint(equalTo: topAnchor),
            glassSurface.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])

        let container = NSView()
        label.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .semibold)
        label.textColor = .labelColor
        label.alignment = .center
        label.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 10),
            label.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -10),
            label.centerYAnchor.constraint(equalTo: container.centerYAnchor)
        ])
        AppKitGlass.setContent(container, in: glassSurface)
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func setPercentage(_ percentage: Int) {
        label.stringValue = "缩放 \(percentage)%"
        let size = label.intrinsicContentSize
        frame = CGRect(x: 8, y: 8, width: ceil(size.width) + 20, height: 26)
    }
}
