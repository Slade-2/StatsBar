import AppKit

struct AnnotationViewport {
    let imageSize: CGSize
    let bounds: CGRect

    var scale: CGFloat { max(0.001, bounds.width / imageSize.width) }
    var imageRect: CGRect { bounds }

    func pixelPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(max(((point.x - imageRect.minX) / scale).rounded(), 0), imageSize.width),
                y: min(max(((point.y - imageRect.minY) / scale).rounded(), 0), imageSize.height))
    }

    func viewPoint(_ point: CGPoint) -> CGPoint {
        CGPoint(x: imageRect.minX + point.x * scale, y: imageRect.minY + point.y * scale)
    }
}

/// A four-tool canvas; only objects change during interaction. No full-image
/// exports or preview snapshots are made while the pointer is moving.
@MainActor
final class AnnotationCanvas: NSView, NSTextViewDelegate {
    let document: AnnotationDocument
    let renderer: AnnotationRenderer
    private var imageSize: CGSize
    private(set) var tool: AnnotationTool?
    private var styles = Dictionary(uniqueKeysWithValues: AnnotationTool.allCases.map { ($0, AnnotationStyle(points: $0.defaultPoints)) })
    private var redactionPoints: [AnnotationRedactionMode: CGFloat] = [.mosaic: 12, .blur: 12]
    let pixelsPerPoint: CGFloat
    var style: AnnotationStyle { styles[tool ?? .arrow]! }
    var pointRange: ClosedRange<CGFloat> { tool == .mosaic ? style.redactionMode.pointRange : (tool ?? .arrow).pointRange }
    private(set) var selectedID: UUID?
    var onStateChange: (() -> Void)?
    var onCancel: (() -> Void)?
    var onDoubleClick: (() -> Void)?

    private var dragStart: CGPoint?
    private var movingObject: AnnotationObject?
    private var draft: AnnotationObject?
    private var textObject: AnnotationObject?
    private(set) var textEditor: NSTextView?

    init(image: ScreenshotImage, document: AnnotationDocument) {
        self.document = document
        pixelsPerPoint = CGFloat(image.cgImage.width) / image.pointSize.width
        renderer = AnnotationRenderer(image: image)
        imageSize = CGSize(width: image.cgImage.width, height: image.cgImage.height)
        super.init(frame: .zero)
        document.onChange = { [weak self] in
            guard let self else { return }
            if !self.document.objects.contains(where: { $0.id == self.selectedID }) { self.selectedID = nil }
            self.syncSelectedStyle()
            self.needsDisplay = true
            self.onStateChange?()
        }
        setAccessibilityLabel("截图标注画布")
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    var viewport: AnnotationViewport { AnnotationViewport(imageSize: imageSize, bounds: bounds) }

    func chooseTool(_ tool: AnnotationTool?) {
        finishStyleChange()
        commitText()
        self.tool = tool
        selectedID = nil
        needsDisplay = true
        onStateChange?()
    }

    func chooseColor(_ color: AnnotationColor) {
        finishStyleChange()
        guard let tool else { return }
        styles[tool]!.color = color
        if textObject != nil { textObject?.color = color; fitTextEditor() }
        updateSelected { $0.color = color }
    }

    func chooseSize(_ points: CGFloat) {
        guard let tool else { return }
        let value = min(max(points.rounded(), pointRange.lowerBound), pointRange.upperBound)
        styles[tool]!.points = value
        if tool == .mosaic { redactionPoints[style.redactionMode] = value }
        let size = value * pixelsPerPoint
        if textObject != nil { textObject?.size = size; fitTextEditor() }
        updateSelected { $0.size = size }
    }

    func chooseRedactionMode(_ mode: AnnotationRedactionMode) {
        finishStyleChange()
        guard tool == .mosaic else { return }
        redactionPoints[style.redactionMode] = style.points
        styles[.mosaic]!.redactionMode = mode
        styles[.mosaic]!.points = redactionPoints[mode]!
        let size = style.points * pixelsPerPoint
        updateSelected { $0.redactionMode = mode; $0.size = size }
    }

    func beginStyleChange() { document.beginContinuousChange() }
    func finishStyleChange() { document.endContinuousChange() }

    private func syncSelectedStyle() {
        guard let selected = document.objects.first(where: { $0.id == selectedID }) else { return }
        tool = selected.tool
        styles[selected.tool] = AnnotationStyle(color: selected.color, points: selected.size / pixelsPerPoint,
                                               redactionMode: selected.redactionMode)
        if selected.tool == .mosaic { redactionPoints[selected.redactionMode] = selected.size / pixelsPerPoint }
    }

    private func updateSelected(_ mutation: (inout AnnotationObject) -> Void) {
        var objects = document.objects
        if let index = objects.firstIndex(where: { $0.id == selectedID }) {
            mutation(&objects[index])
            document.replace(with: objects)
        }
        needsDisplay = true
        onStateChange?()
    }

    private func newObject(_ tool: AnnotationTool, at point: CGPoint) -> AnnotationObject {
        let style = styles[tool]!
        return AnnotationObject(tool: tool, color: style.color, size: style.points * pixelsPerPoint, start: point, end: point, redactionMode: style.redactionMode)
    }

    override func layout() {
        super.layout()
        fitTextEditor()
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        bounds.fill()
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        var objects = document.objects.filter { $0.id != textObject?.id }
        if let draft {
            if let index = objects.firstIndex(where: { $0.id == draft.id }) { objects[index] = draft }
            else { objects.append(draft) }
        }
        let viewport = viewport
        context.saveGState()
        context.translateBy(x: viewport.imageRect.minX, y: viewport.imageRect.minY)
        context.scaleBy(x: viewport.scale, y: viewport.scale)
        renderer.draw(objects, in: context)
        if let selected = objects.first(where: { $0.id == selectedID }) {
            context.setStrokeColor(NSColor.controlAccentColor.cgColor)
            context.setLineWidth(1 / viewport.scale)
            context.setLineDash(phase: 0, lengths: [4 / viewport.scale, 3 / viewport.scale])
            context.stroke(selected.bounds.insetBy(dx: -3 / viewport.scale, dy: -3 / viewport.scale))
        }
        context.restoreGState()
    }

    override func mouseDown(with event: NSEvent) {
        let wasEditing = textEditor != nil
        finishStyleChange()
        commitText()
        window?.makeFirstResponder(self)
        let location = convert(event.locationInWindow, from: nil)
        guard viewport.imageRect.contains(location) else {
            selectedID = nil; needsDisplay = true; return
        }
        let point = viewport.pixelPoint(location)
        let hit = document.objects.last { $0.contains(point, tolerance: 6 / viewport.scale) }
        if event.clickCount == 2, let hit, hit.tool == .text {
            beginText(hit)
            return
        }
        if event.clickCount == 2 { onDoubleClick?(); return }
        if let hit {
            selectedID = hit.id
            movingObject = hit
            dragStart = point
            syncSelectedStyle()
        } else if tool == .text {
            if !wasEditing {
                beginText(newObject(.text, at: point))
            }
            return
        } else if let tool {
            selectedID = nil
            dragStart = point
            draft = newObject(tool, at: point)
        }
        needsDisplay = true
        onStateChange?()
    }

    override func mouseDragged(with event: NSEvent) {
        guard let dragStart else { return }
        let point = viewport.pixelPoint(convert(event.locationInWindow, from: nil))
        if let movingObject {
            draft = movingObject.moved(by: CGPoint(x: point.x - dragStart.x, y: point.y - dragStart.y))
        } else {
            draft?.end = point
        }
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        guard dragStart != nil else { return }
        mouseDragged(with: event)
        if let draft {
            var objects = document.objects
            if let index = objects.firstIndex(where: { $0.id == draft.id }) {
                objects[index] = draft
                document.replace(with: objects)
            } else if (draft.tool == .arrow && hypot(draft.end.x - draft.start.x, draft.end.y - draft.start.y) >= 2)
                        || (draft.rect.width >= 2 && draft.rect.height >= 2) {
                objects.append(draft)
                document.replace(with: objects)
                selectedID = draft.id
            }
        }
        dragStart = nil
        movingObject = nil
        draft = nil
        needsDisplay = true
        onStateChange?()
    }

    func undoAnnotation() {
        finishStyleChange()
        commitText()
        document.undo()
    }

    func redoAnnotation() {
        finishStyleChange()
        commitText()
        document.redo()
    }

    @objc func undo(_ sender: Any?) { undoAnnotation() }
    @objc func redo(_ sender: Any?) { redoAnnotation() }
    @objc override func deleteBackward(_ sender: Any?) { deleteSelected() }
    @objc override func deleteForward(_ sender: Any?) { deleteSelected() }

    func deleteSelected() {
        finishStyleChange()
        document.replace(with: document.objects.filter { $0.id != selectedID })
        selectedID = nil
        needsDisplay = true
    }

    override func keyDown(with event: NSEvent) {
        if HotkeyConfig.isCancelKey(event.keyCode) { onCancel?(); return }
        if event.keyCode == 51 || event.keyCode == 117 { deleteSelected(); return }
        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) { onCancel?() }

    private func beginText(_ object: AnnotationObject) {
        selectedID = object.id
        tool = .text
        styles[.text] = AnnotationStyle(color: object.color, points: object.size / pixelsPerPoint)
        textObject = object
        guard let input = window?.fieldEditor(true, for: self) as? NSTextView else { return }
        input.isFieldEditor = true
        input.isRichText = false
        input.importsGraphics = false
        input.allowsUndo = false
        input.drawsBackground = false
        input.backgroundColor = .clear
        input.focusRingType = .none
        input.markedTextAttributes = [.underlineStyle: NSUnderlineStyle.single.rawValue,
                                      .foregroundColor: object.color.nsColor, .backgroundColor: NSColor.clear]
        input.textContainerInset = CGSize(width: 3, height: 3)
        input.textContainer?.lineFragmentPadding = 0
        input.textContainer?.widthTracksTextView = false
        input.textContainer?.containerSize = CGSize(width: 100_000, height: 100_000)
        input.isAutomaticQuoteSubstitutionEnabled = false
        input.isAutomaticDashSubstitutionEnabled = false
        input.string = object.text
        input.delegate = self
        input.setAccessibilityLabel("标注文字，Command Return 确认")
        textEditor = input
        addSubview(input)
        fitTextEditor()
        window?.makeFirstResponder(input)
        input.setSelectedRange(NSRange(location: 0, length: input.string.utf16.count))
        needsDisplay = true
        onStateChange?()
    }

    func textDidChange(_ notification: Notification) { fitTextEditor() }

    private func fitTextEditor() {
        guard let textEditor, var object = textObject else { return }
        object.text = textEditor.string
        let origin = viewport.viewPoint(object.start)
        let font = NSFont.systemFont(ofSize: object.size * viewport.scale, weight: .semibold)
        if textEditor.font != font { textEditor.font = font }
        if textEditor.textColor != object.color.nsColor { textEditor.textColor = object.color.nsColor }
        textEditor.insertionPointColor = object.color.nsColor
        textEditor.markedTextAttributes = [.underlineStyle: NSUnderlineStyle.single.rawValue,
                                           .foregroundColor: object.color.nsColor, .backgroundColor: NSColor.clear]
        let size = object.textSize
        textEditor.frame = CGRect(x: origin.x - 3, y: origin.y - 3,
            width: max(100, size.width * viewport.scale + 10),
            height: max(30, size.height * viewport.scale + 8))
    }

    func commitText() {
        finishStyleChange()
        guard var object = textObject, let editor = textEditor else { return }
        if editor.hasMarkedText() { editor.unmarkText() }
        object.text = editor.string
        textObject = nil
        textEditor = nil
        editor.delegate = nil
        editor.removeFromSuperview()
        window?.makeFirstResponder(self)
        var objects = document.objects
        if let index = objects.firstIndex(where: { $0.id == object.id }) {
            if object.text.isEmpty { objects.remove(at: index) }
            else { objects[index] = object }
        } else if !object.text.isEmpty { objects.append(object) }
        document.replace(with: objects)
        selectedID = objects.contains(where: { $0.id == object.id }) ? object.id : nil
        needsDisplay = true
        onStateChange?()
    }

    func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard !textView.hasMarkedText() else { return false }
        if commandSelector == #selector(cancelOperation(_:)) { onCancel?(); return true }
        if commandSelector == #selector(insertTab(_:)) || commandSelector == #selector(insertBacktab(_:)) {
            commitText(); return true
        }
        if commandSelector == #selector(insertNewline(_:)) {
            textView.insertNewlineIgnoringFieldEditor(nil)
            return true
        }
        return false
    }

    func object(at point: CGPoint) -> AnnotationObject? {
        let pixel = viewport.pixelPoint(point)
        return document.objects.last { $0.contains(pixel, tolerance: 6 / viewport.scale) }
    }

    func setSourceRect(_ rect: CGRect) {
        renderer.setSourceRect(rect)
        imageSize = renderer.sourceRect.size
        fitTextEditor()
        needsDisplay = true
    }

    func resetAnnotations() {
        discardText()
        dragStart = nil
        movingObject = nil
        draft = nil
        selectedID = nil
        document.reset()
        needsDisplay = true
    }

    private func discardText() {
        let editor = textEditor
        textObject = nil
        textEditor = nil
        editor?.delegate = nil
        editor?.unmarkText()
        editor?.string = ""
        editor?.removeFromSuperview()
    }

    func releaseResources() {
        resetAnnotations()
        renderer.releaseSource()
        document.onChange = nil
        onStateChange = nil
        onCancel = nil
        onDoubleClick = nil
    }
}
