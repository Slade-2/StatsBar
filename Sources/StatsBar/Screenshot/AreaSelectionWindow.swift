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

// Adapted from OMARVII/Shotnix; single-display frozen selection.
import AppKit

/// One frozen-display session; its source is released explicitly on close.
@MainActor
final class AreaSelectionWindow: NSPanel {
    var onAction: ((ScreenshotAction) -> Void)?
    var onClose: (() -> Void)?
    private(set) var selectionView: SelectionOverlayView?
    private var escapeMonitor: Any?
    private var shiftPending = false
    private var shiftHeld = false

    init(frozen: ScreenshotImage, screenFrame: CGRect, pinHotkey: String = "⌥⌘P") {
        let view = SelectionOverlayView(frozen: frozen, screenFrame: screenFrame)
        view.shortcutCard.pinHotkey = pinHotkey
        selectionView = view
        super.init(contentRect: screenFrame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = true
        backgroundColor = .black
        level = .screenSaver
        acceptsMouseMovedEvents = true
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        contentView = view
        view.frame = CGRect(origin: .zero, size: screenFrame.size)
        view.onAction = { [weak self] action in self?.onAction?(action) }
        view.onCancel = { [weak self] in self?.cancel() }
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func show() {
        orderFrontRegardless()
        if let view = selectionView { view.pointerMoved(to: view.convert(convertPoint(fromScreen: NSEvent.mouseLocation), from: nil)) }
        if !isKeyWindow { makeKey(); makeFirstResponder(selectionView) }
        guard escapeMonitor == nil else { return }
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, self.isVisible, HotkeyConfig.isCancelKey(event.keyCode) else { return event }
            self.cancel()
            return nil
        }
    }

    override func sendEvent(_ event: NSEvent) {
        let editing = selectionView?.canvas.textEditor != nil && firstResponder is NSTextView
        if event.type == .flagsChanged, event.keyCode == 56 || event.keyCode == 60 {
            let held = event.modifierFlags.contains(.shift)
            if held && !shiftHeld {
                shiftPending = !editing && event.modifierFlags.intersection([.command, .control, .option]).isEmpty
            } else if !held && shiftHeld {
                if shiftPending && !editing { selectionView?.toggleColorFormat() }
                shiftPending = false
            }
            shiftHeld = held
        } else if (event.type == .flagsChanged && !event.modifierFlags.intersection([.command, .control, .option]).isEmpty)
                    || event.type == .keyDown || event.type == .leftMouseDown || event.type == .leftMouseDragged || event.type == .rightMouseDown || event.type == .scrollWheel {
            shiftPending = false
        }
        if event.type == .keyDown, !editing, event.keyCode == 8,
           event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty,
           selectionView?.copyColor() == true { return }
        defer {
            if [.leftMouseDown, .leftMouseDragged, .leftMouseUp].contains(event.type), let view = selectionView {
                view.refreshAccessories(at: view.convert(event.locationInWindow, from: nil))
            }
        }
        if event.type == .mouseMoved, let view = selectionView {
            view.pointerMoved(to: view.convert(event.locationInWindow, from: nil))
        }
        if event.type == .keyDown, !(firstResponder is NSTextView), selectionView?.switchCandidate(with: event) == true { return }
        if event.type == .scrollWheel, selectionView?.handleScroll(event) == true { return }
        if event.type == .rightMouseDown { cancel(); return }
        if event.type == .keyDown, !(firstResponder is NSTextView), selectionView?.nudge(with: event) == true { return }
        super.sendEvent(event)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if flags == .command, event.keyCode == 36 || event.keyCode == 76 {
            if selectionView?.isBusy == false { selectionView?.canvas.commitText() }
            return true
        }
        if event.charactersIgnoringModifiers?.lowercased() == "z", flags == .command || flags == [.command, .shift] {
            guard selectionView?.isBusy == false else { return true }
            if flags.contains(.shift) { selectionView?.canvas.redoAnnotation() }
            else { selectionView?.canvas.undoAnnotation() }
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    override func cancelOperation(_ sender: Any?) { cancel() }
    func cancel() { close() }

    var captureRect: CGRect? {
        guard let rect = selectionView?.selection else { return nil }
        return CGRect(x: frame.minX + rect.minX, y: frame.maxY - rect.maxY, width: rect.width, height: rect.height)
    }

    override func close() {
        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
        escapeMonitor = nil
        disableCursorRects()
        discardCursorRects()
        selectionView?.releaseResources()
        selectionView = nil
        contentView = nil
        onAction = nil
        orderOut(nil)
        NSCursor.arrow.set()
        let callback = onClose
        onClose = nil
        super.close()
        callback?()
    }
}

@MainActor
final class SelectionOverlayView: NSView {
    var onAction: ((ScreenshotAction) -> Void)?
    var onCancel: (() -> Void)?
    private var frozen: ScreenshotImage?
    let canvas: AnnotationCanvas
    private let scale: CGFloat
    private let screenFrame: CGRect
    private(set) var selection: CGRect?
    let toolbar = ScreenshotToolbar()
    let options = AnnotationOptionsBar()
    private let toolsContainer = AppKitGlass.makePassthroughContainer(spacing: 10)
    private let toolsHost = PassthroughOverlayHostView()
    private let dimensionBadge = SelectionDimensionBadge()
    private let chrome = SelectionChromeView()
    let magnifier = ScreenshotMagnifier()
    let shortcutCard = ScreenshotShortcutCard()
    private var message: String?
    private(set) var isBusy = false
    private enum Drag {
        case draw(CGPoint, CGRect?)
        case move(CGPoint, CGRect)
        case resize(SelectionHandle, CGRect)
    }
    private var drag: Drag?
    private var drawDistance: CGFloat = 0
    private var drawStart = CGPoint.zero
    private let detector: CaptureCandidateDetector
    private var candidates: [CGRect] = []
    private var candidateIndex = 0
    private var candidateWheel = ScreenshotScrollSteps()
    private var pointer: CGPoint?
    var candidate: CGRect? { candidates.indices.contains(candidateIndex) ? candidates[candidateIndex] : nil }

    init(frozen: ScreenshotImage, screenFrame: CGRect? = nil) {
        let frame = screenFrame ?? CGRect(origin: .zero, size: frozen.pointSize)
        self.screenFrame = frame
        detector = CaptureCandidateDetector(screenFrame: frame)
        self.frozen = frozen
        canvas = AnnotationCanvas(image: frozen, document: AnnotationDocument())
        scale = CGFloat(frozen.cgImage.width) / frozen.pointSize.width
        super.init(frame: CGRect(origin: .zero, size: frozen.pointSize))
        detector.onCandidates = { [weak self] rects in
            guard let self, self.selection == nil, self.drag == nil else { return }
            self.candidates = rects; self.candidateIndex = 0
            self.needsDisplay = true; self.chrome.needsDisplay = true
            self.updateDimensionBadge()
        }
        canvas.clipsToBounds = true
        canvas.isHidden = true
        addSubview(canvas)
        canvas.onCancel = { [weak self] in self?.onCancel?() }
        canvas.onScroll = { [weak self] in _ = self?.handleScroll($0) }
        canvas.onDoubleClick = { [weak self] in self?.onAction?(.copy) }
        canvas.onStateChange = { [weak self] in
            guard let self else { return }
            self.toolbar.refresh()
            self.options.refresh()
            self.layoutTools()
            self.refreshAccessories()
            self.window?.invalidateCursorRects(for: self)
        }
        chrome.owner = self
        chrome.frame = bounds
        chrome.autoresizingMask = [.width, .height]
        addSubview(chrome)
        dimensionBadge.isHidden = true
        addSubview(dimensionBadge)
        toolsContainer.frame = bounds
        toolsContainer.autoresizingMask = [.width, .height]
        toolsHost.frame = bounds
        toolsHost.autoresizingMask = [.width, .height]
        AppKitGlass.setContent(toolsHost, in: toolsContainer)
        options.bind(to: canvas)
        options.isHidden = true
        toolsHost.addSubview(options)
        toolbar.bind(to: canvas)
        toolbar.isHidden = true
        toolbar.onAction = { [weak self] action in self?.onAction?(action) }
        toolbar.onCancel = { [weak self] in self?.onCancel?() }
        toolsHost.addSubview(toolbar)
        addSubview(toolsContainer)
        addSubview(shortcutCard)
        addSubview(magnifier)
        layoutAccessories()
        setAccessibilityLabel("截图选区：拖动框选，边框移动，八个手柄缩放，方向键微调")
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard bounds.contains(local) else { return nil }
        if (!toolbar.isHidden && toolbar.frame.contains(local)) || (!options.isHidden && options.frame.contains(local)) {
            return super.hitTest(point)
        }
        guard !isBusy, let selection else { return self }
        if handle(at: local, selection: selection) != nil || isBorder(local, selection: selection) { return self }
        guard selection.contains(local) else { return self }
        let canvasPoint = canvas.convert(local, from: self)
        if canvas.tool != nil || canvas.object(at: canvasPoint) != nil
            || canvas.textEditor?.frame.contains(canvasPoint) == true { return super.hitTest(point) }
        return self
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
        guard let selection else { return }
        addCursorRect(selection, cursor: canvas.tool == nil ? .openHand : .crosshair)
        for handle in SelectionHandle.allCases {
            let point = handle.point(in: selection)
            let cursor: NSCursor = (handle == .left || handle == .right) ? .resizeLeftRight : .resizeUpDown
            addCursorRect(CGRect(x: point.x - 6, y: point.y - 6, width: 12, height: 12), cursor: cursor)
        }
        // The selection cursor must not spill over its floating controls.
        if !toolbar.isHidden { addCursorRect(toolbar.frame, cursor: .arrow) }
        if !options.isHidden { addCursorRect(options.frame, cursor: .arrow) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let frozen, let context = NSGraphicsContext.current?.cgContext else { return }
        AnnotationRenderer.drawUpright(frozen.cgImage, in: bounds, context: context)
        let dim = NSBezierPath(rect: bounds)
        if let region = selection ?? candidate { dim.appendRect(region) }
        dim.windingRule = .evenOdd
        NSColor.black.withAlphaComponent(0.28).setFill()
        dim.fill()
    }

    func drawSelection() {
        guard let selection = selection ?? candidate else { return }
        NSColor.white.withAlphaComponent(0.55).setStroke()
        let innerBorder = NSBezierPath(rect: selection.insetBy(dx: 0.75, dy: 0.75))
        innerBorder.lineWidth = 0.5
        innerBorder.stroke()

        NSColor.controlAccentColor.setStroke()
        let border = NSBezierPath(rect: selection)
        border.lineWidth = 1.5
        border.stroke()

        for handle in self.selection == nil ? [] : SelectionHandle.allCases {
            let point = handle.point(in: selection)
            let rect = CGRect(x: point.x - 4.5, y: point.y - 4.5, width: 9, height: 9)
            NSGraphicsContext.saveGraphicsState()
            let shadow = NSShadow()
            shadow.shadowColor = NSColor.black.withAlphaComponent(0.35)
            shadow.shadowBlurRadius = 3
            shadow.shadowOffset = NSSize(width: 0, height: -1)
            shadow.set()
            let knob = NSBezierPath(ovalIn: rect)
            NSColor.white.setFill()
            knob.fill()
            NSGraphicsContext.restoreGraphicsState()

            NSColor.controlAccentColor.setStroke()
            let ring = NSBezierPath(ovalIn: rect)
            ring.lineWidth = 1.5
            ring.stroke()
        }
    }

    private func updateDimensionBadge() {
        guard let region = selection ?? candidate else {
            dimensionBadge.isHidden = true
            return
        }
        let label = message ?? "\(Int(region.width)) × \(Int(region.height)) pt"
        dimensionBadge.update(text: label)
        let size = dimensionBadge.preferredSize
        let x = min(max(region.minX, 8), max(8, bounds.maxX - size.width - 8))
        let y = max(8, region.minY - size.height - 8)
        dimensionBadge.frame = CGRect(x: x, y: y, width: size.width, height: size.height)
        dimensionBadge.isHidden = false
    }

    override func mouseDown(with event: NSEvent) {
        guard !isBusy, drag == nil else { return }
        canvas.commitText()
        window?.makeFirstResponder(self)
        message = nil
        let point = clamped(convert(event.locationInWindow, from: nil))
        if let selection, selection.contains(point), canvas.tool == nil, !canvas.isDragging, event.clickCount == 2 { onAction?(.copy); return }
        if let selection, let handle = handle(at: point, selection: selection) {
            drag = .resize(handle, selection)
        } else if let selection, selection.contains(point) || isBorder(point, selection: selection) {
            drag = .move(point, selection)
        } else {
            canvas.resetAnnotations()
            let proposed = selection == nil && candidate?.contains(point) == true ? candidate : nil
            drag = .draw(point, proposed)
            drawDistance = 0
            drawStart = convert(event.locationInWindow, from: nil)
            detector.invalidate()
            setSelection(nil)
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard !isBusy else { return }
        let point = clamped(convert(event.locationInWindow, from: nil))
        switch drag {
        case .draw(let start, _):
            let raw = convert(event.locationInWindow, from: nil)
            drawDistance = max(drawDistance, hypot(raw.x - drawStart.x, raw.y - drawStart.y))
            guard drawDistance >= 4 else { return }
            let rect = CGRect(x: min(start.x, point.x), y: min(start.y, point.y),
                width: abs(start.x - point.x), height: abs(start.y - point.y))
            setSelection(rect.width >= 1 && rect.height >= 1 ? rect : nil)
        case .move(let start, let rect):
            setSelection(SelectionGeometry.moved(rect, by: CGPoint(x: point.x - start.x, y: point.y - start.y), bounds: bounds))
        case .resize(let handle, let rect):
            setSelection(handle.resized(rect, to: point, bounds: bounds))
        case nil: break
        }
    }

    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        if case .draw(_, let proposed) = drag, drawDistance < 4 { setSelection(proposed) }
        drag = nil
        if selection == nil { pointer = nil; pointerMoved(to: convert(event.locationInWindow, from: nil)) }
        refreshAccessories(at: convert(event.locationInWindow, from: nil))
    }

    func pointerMoved(to point: CGPoint) {
        guard bounds.contains(point), !isBusy else { return }
        let moved = pointer != point
        refreshAccessories(at: point)
        guard moved else { return }
        candidateWheel.reset()
        if selection == nil, drag == nil { detector.hover(at: point) }
    }

    @discardableResult
    func switchCandidate(with event: NSEvent) -> Bool {
        guard !isBusy, selection == nil, drag == nil, event.keyCode == 48,
              event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        changeCandidate(by: event.modifierFlags.contains(.shift) ? -1 : 1)
        return true
    }

    private func changeCandidate(by step: Int) {
        candidateIndex = max(0, min(candidates.count - 1, candidateIndex + step))
        needsDisplay = true; chrome.needsDisplay = true
        updateDimensionBadge()
    }
    override func rightMouseDown(with event: NSEvent) { onCancel?() }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
    override func keyDown(with event: NSEvent) {
        if HotkeyConfig.isCancelKey(event.keyCode) { onCancel?(); return }
        guard !isBusy else { return }
        if switchCandidate(with: event) { return }
        if event.keyCode == 51 || event.keyCode == 117 { canvas.deleteSelected(); return }
        if !nudge(with: event) { super.keyDown(with: event) }
    }

    @discardableResult
    func handleScroll(_ event: NSEvent) -> Bool {
        guard !isBusy, drag == nil, !canvas.isDragging else { return false }
        if selection == nil, canvas.tool == nil, canvas.selectedID == nil {
            changeCandidate(by: candidateWheel.step(event))
            return true
        }
        guard let selection else { return false }
        let point = convert(event.locationInWindow, from: nil)
        guard selection.contains(point),
              (toolbar.isHidden || !toolbar.frame.contains(point)),
              (options.isHidden || !options.frame.contains(point)),
              canvas.tool != nil || canvas.selectedID != nil else { return false }
        options.thickness.scrollWheel(with: event)
        return true
    }

    override func scrollWheel(with event: NSEvent) {
        if !handleScroll(event) { super.scrollWheel(with: event) }
    }

    @discardableResult
    func nudge(with event: NSEvent) -> Bool {
        guard !isBusy, let selection, [123, 124, 125, 126].contains(Int(event.keyCode)),
              event.modifierFlags.intersection([.command, .control, .option]).isEmpty else { return false }
        let amount: CGFloat = event.modifierFlags.contains(.shift) ? 10 : 1
        var delta = CGPoint.zero
        switch event.keyCode {
        case 123: delta.x = -amount
        case 124: delta.x = amount
        case 125: delta.y = amount
        default: delta.y = -amount
        }
        setSelection(SelectionGeometry.moved(selection, by: delta, bounds: bounds))
        return true
    }

    private func setSelection(_ rect: CGRect?) {
        if rect != nil {
            detector.invalidate(); candidates = []; candidateIndex = 0; candidateWheel.reset()
        }
        selection = rect
        toolbar.isHidden = rect == nil
        canvas.isHidden = rect == nil
        if let rect {
            canvas.frame = rect
            canvas.setSourceRect(CGRect(x: rect.minX * scale, y: rect.minY * scale,
                width: rect.width * scale, height: rect.height * scale))
            layoutTools()
        }
        layoutTools()
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
        chrome.needsDisplay = true
        updateDimensionBadge()
        refreshAccessories()
    }

    private func layoutTools() {
        options.isHidden = selection == nil || canvas.tool == nil
        if options.isHidden { options.thickness.finishInteraction() }
        guard let selection else { return }
        let frames = SelectionGeometry.toolbarFrames(selection: selection, primary: toolbar.preferredSize,
            secondary: options.isHidden ? nil : options.preferredSize, bounds: bounds)
        toolbar.frame = frames.primary
        if let frame = frames.secondary { options.frame = frame }
    }

    private func handle(at point: CGPoint, selection: CGRect) -> SelectionHandle? {
        SelectionHandle.allCases.first {
            let center = $0.point(in: selection)
            return abs(point.x - center.x) <= 6 && abs(point.y - center.y) <= 6
        }
    }

    private func isBorder(_ point: CGPoint, selection: CGRect) -> Bool {
        selection.insetBy(dx: -4, dy: -4).contains(point)
            && !selection.insetBy(dx: 4, dy: 4).contains(point)
    }

    private func clamped(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(max(point.x.rounded(), 0), bounds.width), y: min(max(point.y.rounded(), 0), bounds.height))
    }

    override func layout() {
        super.layout()
        layoutAccessories()
    }

    private func layoutAccessories() {
        shortcutCard.frame = CGRect(x: 12, y: max(8, bounds.height - shortcutCard.preferredSize.height - 12),
            width: min(shortcutCard.preferredSize.width, max(0, bounds.width - 24)), height: shortcutCard.preferredSize.height)
    }

    func refreshAccessories(at point: CGPoint? = nil) {
        if let point { pointer = point }
        shortcutCard.avoid(pointer: pointer, selection: selection)
        guard let point = pointer, bounds.contains(point),
              toolbar.isHidden || !toolbar.frame.contains(point),
              options.isHidden || !options.frame.contains(point),
              drag == nil, !canvas.isDragging, !isBusy, let frozen else { magnifier.isHidden = true; return }
        let global = CGPoint(x: screenFrame.minX + point.x, y: screenFrame.maxY - point.y)
        guard let pixel = ScreenshotGeometry.pixelPoint(at: global, screenFrame: screenFrame, scale: scale) else {
            magnifier.isHidden = true; return
        }
        magnifier.update(image: frozen.cgImage, pixel: pixel, coordinates: global)
        let size = magnifier.preferredSize
        var x = point.x + 20; var y = point.y + 20
        if x + size.width > bounds.maxX - 8 { x = point.x - size.width - 20 }
        if y + size.height > bounds.maxY - 8 { y = point.y - size.height - 20 }
        magnifier.frame = CGRect(x: min(max(8, x), max(8, bounds.width - size.width - 8)),
            y: min(max(8, y), max(8, bounds.height - size.height - 8)), width: size.width, height: size.height)
        magnifier.isHidden = false
    }

    func toggleColorFormat() {
        guard drag == nil, !canvas.isDragging, !isBusy, canvas.textEditor == nil else { return }
        magnifier.toggleFormat()
    }

    func copyColor() -> Bool {
        guard drag == nil, !canvas.isDragging, !isBusy, canvas.textEditor == nil, !magnifier.isHidden else { return false }
        return magnifier.copyColor()
    }

    func makeImage() -> ScreenshotImage? {
        guard selection != nil, frozen != nil else { return nil }
        canvas.commitText()
        return canvas.renderer.export(canvas.document.objects)
    }

    func setBusy(_ busy: Bool) { isBusy = busy; toolbar.setBusy(busy); options.setBusy(busy); refreshAccessories() }
    func showMessage(_ message: String) { self.message = message; chrome.needsDisplay = true; updateDimensionBadge() }

    func releaseResources() {
        detector.cancel()
        magnifier.releaseResources()
        shortcutCard.layer?.removeAllAnimations()
        candidates = []
        frozen = nil
        options.releaseResources()
        canvas.releaseResources()
        onAction = nil
        onCancel = nil
        toolbar.onAction = nil
        toolbar.onCancel = nil
    }
}


/// Selection adornments stay above the clipped annotation canvas without
/// intercepting events. The toolbar is a separate sibling above both.
@MainActor
private final class SelectionChromeView: NSView {
    weak var owner: SelectionOverlayView?
    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) { owner?.drawSelection() }
}

/// Floating Liquid Glass capsule displaying selection dimensions or status messages.
@MainActor
private final class SelectionDimensionBadge: NSView {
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

    var preferredSize: CGSize {
        let textSize = label.intrinsicContentSize
        return CGSize(width: ceil(textSize.width) + 20, height: 26)
    }

    func update(text: String) {
        guard label.stringValue != text else { return }
        label.stringValue = text
    }
}
