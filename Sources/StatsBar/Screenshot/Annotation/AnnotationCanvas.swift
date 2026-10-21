import AppKit

struct AnnotationViewport {
    let imageSize: CGSize
    let bounds: CGRect

    var scale: CGFloat {
        max(0.001, min(max(1, bounds.width - 32) / imageSize.width,
                       max(1, bounds.height - 32) / imageSize.height))
    }

    var imageRect: CGRect {
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        return CGRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2,
                      width: size.width, height: size.height)
    }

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
    private let imageSize: CGSize
    private(set) var tool = AnnotationTool.arrow
    private(set) var color = AnnotationColor.red
    private(set) var weight = AnnotationWeight.medium
    private(set) var selectedID: UUID?
    var onStateChange: (() -> Void)?
    var onCancel: (() -> Void)?

    private var dragStart: CGPoint?
    private var movingObject: AnnotationObject?
    private var draft: AnnotationObject?
    private var textObject: AnnotationObject?
    private(set) var textEditor: NSTextView?

    init(image: ScreenshotImage, document: AnnotationDocument) {
        self.document = document
        renderer = AnnotationRenderer(image: image)
        imageSize = CGSize(width: image.cgImage.width, height: image.cgImage.height)
        super.init(frame: .zero)
        document.onChange = { [weak self] in
            guard let self else { return }
            if !self.document.objects.contains(where: { $0.id == self.selectedID }) { self.selectedID = nil }
            self.needsDisplay = true
            self.onStateChange?()
        }
        setAccessibilityLabel("截图标注画布")
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    var viewport: AnnotationViewport { AnnotationViewport(imageSize: imageSize, bounds: bounds) }

    func chooseTool(_ tool: AnnotationTool) {
        commitText()
        self.tool = tool
        selectedID = nil
        needsDisplay = true
        onStateChange?()
    }

    func chooseColor(_ color: AnnotationColor) {
        commitText()
        self.color = color
        updateSelected { $0.color = color }
    }

    func chooseWeight(_ weight: AnnotationWeight) {
        commitText()
        self.weight = weight
        updateSelected { $0.weight = weight }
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
        if let hit {
            selectedID = hit.id
            movingObject = hit
            dragStart = point
            color = hit.color
            weight = hit.weight
        } else if tool == .text {
            if !wasEditing {
                beginText(AnnotationObject(tool: .text, color: color, weight: weight, start: point, end: point))
            }
            return
        } else {
            selectedID = nil
            dragStart = point
            draft = AnnotationObject(tool: tool, color: color, weight: weight, start: point, end: point)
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
        commitText()
        document.undo()
    }

    func redoAnnotation() {
        commitText()
        document.redo()
    }

    @objc func undo(_ sender: Any?) { undoAnnotation() }
    @objc func redo(_ sender: Any?) { redoAnnotation() }
    @objc override func deleteBackward(_ sender: Any?) { deleteSelected() }
    @objc override func deleteForward(_ sender: Any?) { deleteSelected() }

    func deleteSelected() {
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
        textObject = object
        let input = AnnotationTextInput(frame: .zero)
        input.isRichText = false
        input.importsGraphics = false
        input.allowsUndo = false
        input.drawsBackground = true
        input.backgroundColor = ([AnnotationColor.white, .yellow, .green].contains(object.color)
            ? NSColor.black : NSColor.white).withAlphaComponent(0.94)
        input.textContainerInset = CGSize(width: 3, height: 3)
        input.textContainer?.lineFragmentPadding = 0
        input.textContainer?.widthTracksTextView = false
        input.textContainer?.containerSize = CGSize(width: 100_000, height: 100_000)
        input.isAutomaticQuoteSubstitutionEnabled = false
        input.isAutomaticDashSubstitutionEnabled = false
        input.string = object.text
        input.delegate = self
        input.onCommit = { [weak self] in self?.commitText() }
        input.onCancel = { [weak self] in self?.onCancel?() }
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
        textEditor.font = .systemFont(ofSize: object.weight.fontSize * viewport.scale, weight: .semibold)
        textEditor.textColor = object.color.nsColor
        textEditor.insertionPointColor = object.color.nsColor
        let size = object.textSize
        textEditor.frame = CGRect(x: origin.x - 3, y: origin.y - 3,
            width: max(100, size.width * viewport.scale + 10),
            height: max(30, size.height * viewport.scale + 8))
    }

    func commitText() {
        guard var object = textObject, let editor = textEditor else { return }
        object.text = editor.string
        textObject = nil
        textEditor = nil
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
}

@MainActor
private final class AnnotationTextInput: NSTextView {
    var onCommit: (() -> Void)?
    var onCancel: (() -> Void)?

    override func cancelOperation(_ sender: Any?) { onCancel?() }
    override func doCommand(by selector: Selector) {
        if selector == #selector(cancelOperation(_:)) { onCancel?() }
        else if selector == #selector(insertTab(_:))
                    || (selector == #selector(insertNewline(_:)) && NSApp.currentEvent?.modifierFlags.contains(.command) == true) {
            onCommit?()
        } else { super.doCommand(by: selector) }
    }
}
