import AppKit

@MainActor
final class AnnotationWindowController: NSWindowController, NSWindowDelegate {
    let canvas: AnnotationCanvas
    private var completion: ((ScreenshotImage?) -> Void)?
    private let tools: NSSegmentedControl
    private let colors: NSSegmentedControl
    private let weights: NSSegmentedControl
    private let undoButton = NSButton(title: "撤销", target: nil, action: nil)
    private let redoButton = NSButton(title: "重做", target: nil, action: nil)

    init(image: ScreenshotImage, on screen: NSScreen, completion: @escaping (ScreenshotImage?) -> Void) {
        self.completion = completion
        canvas = AnnotationCanvas(image: image, document: AnnotationDocument())
        tools = NSSegmentedControl(labels: AnnotationTool.allCases.map(\.title), trackingMode: .selectOne, target: nil, action: nil)
        colors = NSSegmentedControl(labels: AnnotationColor.allCases.map(\.title), trackingMode: .selectOne, target: nil, action: nil)
        weights = NSSegmentedControl(labels: AnnotationWeight.allCases.map(\.title), trackingMode: .selectOne, target: nil, action: nil)
        let visible = screen.visibleFrame
        let size = CGSize(width: min(1000, visible.width - 32), height: min(740, visible.height - 32))
        let window = AnnotationEditorWindow(contentRect: CGRect(x: visible.midX - size.width / 2,
            y: visible.midY - size.height / 2, width: size.width, height: size.height),
            styleMask: [.titled, .closable, .resizable, .miniaturizable], backing: .buffered, defer: false)
        window.title = "截图标注"
        window.isReleasedWhenClosed = false
        window.animationBehavior = .none
        window.contentMinSize = CGSize(width: min(700, size.width), height: min(400, size.height))
        super.init(window: window)
        window.delegate = self
        window.onCancel = { [weak self] in self?.cancel() }
        window.onCommitText = { [weak self] in self?.canvas.commitText() }
        window.onUndo = { [weak self] redo in
            if redo { self?.canvas.redoAnnotation() } else { self?.canvas.undoAnnotation() }
        }
        canvas.onCancel = { [weak self] in self?.cancel() }
        canvas.onStateChange = { [weak self] in self?.refreshControls() }
        buildContent(in: window)
        refreshControls()
    }

    required init?(coder: NSCoder) { nil }

    func present() {
        showWindow(nil)
        window?.makeKeyAndOrderFront(nil)
        window?.makeFirstResponder(canvas)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func buildContent(in window: NSWindow) {
        let root = NSView()
        let top = NSStackView()
        top.orientation = .horizontal
        top.spacing = 8
        tools.target = self; tools.action = #selector(toolChanged)
        colors.target = self; colors.action = #selector(colorChanged)
        weights.target = self; weights.action = #selector(weightChanged)
        for tool in AnnotationTool.allCases {
            tools.setImage(NSImage(systemSymbolName: tool.symbol, accessibilityDescription: tool.title), forSegment: tool.rawValue)
        }
        undoButton.target = self; undoButton.action = #selector(undoAction)
        redoButton.target = self; redoButton.action = #selector(redoAction)
        undoButton.toolTip = "⌘Z"; redoButton.toolTip = "⌘⇧Z"
        let cancel = NSButton(title: "取消", target: self, action: #selector(cancelAction))
        let done = NSButton(title: "完成", target: self, action: #selector(doneAction))
        for view in [tools, undoButton, redoButton, NSView(), cancel, done] { top.addArrangedSubview(view) }
        let options = NSStackView()
        options.orientation = .horizontal
        options.spacing = 10
        let hint = NSTextField(labelWithString: "点选拖动 · Delete 删除 · 双击文字重编 · ⌘↩ 确认文字")
        hint.font = .systemFont(ofSize: 11)
        hint.textColor = .secondaryLabelColor
        for view in [NSTextField(labelWithString: "颜色"), colors,
                     NSTextField(labelWithString: "线宽"), weights, NSView()] { options.addArrangedSubview(view) }
        let toolbar = NSStackView(views: [top, options, hint])
        toolbar.orientation = .vertical
        toolbar.alignment = .leading
        toolbar.spacing = 8
        for view in [toolbar, canvas] { view.translatesAutoresizingMaskIntoConstraints = false; root.addSubview(view) }
        top.translatesAutoresizingMaskIntoConstraints = false
        options.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            toolbar.topAnchor.constraint(equalTo: root.topAnchor, constant: 12),
            toolbar.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 16),
            toolbar.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -16),
            top.widthAnchor.constraint(equalTo: toolbar.widthAnchor),
            options.widthAnchor.constraint(equalTo: toolbar.widthAnchor),
            canvas.topAnchor.constraint(equalTo: toolbar.bottomAnchor, constant: 10),
            canvas.leadingAnchor.constraint(equalTo: root.leadingAnchor),
            canvas.trailingAnchor.constraint(equalTo: root.trailingAnchor),
            canvas.bottomAnchor.constraint(equalTo: root.bottomAnchor)
        ])
        window.contentView = root
    }

    private func refreshControls() {
        tools.selectedSegment = canvas.tool.rawValue
        colors.selectedSegment = canvas.color.rawValue
        weights.selectedSegment = canvas.weight.rawValue
        undoButton.isEnabled = canvas.document.canUndo || canvas.textEditor != nil
        redoButton.isEnabled = canvas.document.canRedo
    }

    @objc private func toolChanged() {
        if let tool = AnnotationTool(rawValue: tools.selectedSegment) { canvas.chooseTool(tool) }
    }
    @objc private func colorChanged() {
        if let color = AnnotationColor(rawValue: colors.selectedSegment) { canvas.chooseColor(color) }
    }
    @objc private func weightChanged() {
        if let weight = AnnotationWeight(rawValue: weights.selectedSegment) { canvas.chooseWeight(weight) }
    }
    @objc private func undoAction() { canvas.undoAnnotation() }
    @objc private func redoAction() { canvas.redoAnnotation() }
    @objc private func cancelAction() { cancel() }
    @objc private func doneAction() { complete() }

    func complete() {
        canvas.commitText()
        guard let image = canvas.renderer.export(canvas.document.objects) else {
            let alert = NSAlert()
            alert.messageText = "无法合成截图"
            alert.informativeText = "图像内存分配失败，请关闭部分窗口后重试。"
            if let window { alert.beginSheetModal(for: window, completionHandler: nil) }
            return
        }
        finish(image)
    }

    func cancel() { finish(nil) }

    private func finish(_ result: ScreenshotImage?) {
        guard let completion else { return }
        self.completion = nil
        window?.close()
        completion(result)
    }

    func windowWillClose(_ notification: Notification) {
        // A traffic-light close cancels just like Esc, with no confirmation.
        let callback = completion
        completion = nil
        callback?(nil)
    }
}

@MainActor
private final class AnnotationEditorWindow: NSWindow {
    var onCancel: (() -> Void)?
    var onUndo: ((Bool) -> Void)?
    var onCommitText: (() -> Void)?

    override func cancelOperation(_ sender: Any?) { onCancel?() }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if flags == .command, event.keyCode == 36 || event.keyCode == 76 {
            onCommitText?()
            return true
        }
        if event.charactersIgnoringModifiers?.lowercased() == "z", flags == .command || flags == [.command, .shift] {
            onUndo?(flags.contains(.shift))
            return true
        }
        return super.performKeyEquivalent(with: event)
    }
}
