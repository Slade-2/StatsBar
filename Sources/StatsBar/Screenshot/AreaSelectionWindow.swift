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

// Adapted from OMARVII/Shotnix, AreaSelectionWindow.swift; v1 area-only subset.
import AppKit

/// Reduced from Shotnix's AreaSelectionWindow: one display, drag and release.
@MainActor
final class AreaSelectionWindow: NSPanel {
    private var completion: ((CGRect?, CGWindowID) -> Void)?

    init(screen: NSScreen, completion: @escaping (CGRect?, CGWindowID) -> Void) {
        self.completion = completion
        super.init(
            contentRect: screen.frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        level = .screenSaver
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        let view = SelectionOverlayView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.onFinish = { [weak self] rect in
            guard let self else { return }
            self.finish(rect.map { self.convertToScreen($0) })
        }
        contentView = view
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    func show() {
        makeKeyAndOrderFront(nil)
        makeFirstResponder(contentView)
        NSCursor.crosshair.set()
    }

    override func cancelOperation(_ sender: Any?) { finish(nil) }

    func cancel() { finish(nil) }

    private func finish(_ rect: CGRect?) {
        guard let completion else { return }
        self.completion = nil
        let id = CGWindowID(windowNumber)
        orderOut(nil)
        contentView = nil
        close()
        NSCursor.arrow.set()
        completion(rect, id)
    }
}

@MainActor
private final class SelectionOverlayView: NSView {
    var onFinish: ((CGRect?) -> Void)?
    private var startPoint: CGPoint?
    private var selection = CGRect.zero

    override var acceptsFirstResponder: Bool { true }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .crosshair)
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.black.withAlphaComponent(0.22).setFill()
        NSBezierPath.fill(bounds)
        guard !selection.isEmpty else { return }
        NSColor.clear.setFill()
        selection.fill(using: .copy)
        NSColor.white.setStroke()
        let border = NSBezierPath(rect: selection.insetBy(dx: 0.5, dy: 0.5))
        border.lineWidth = 1
        border.stroke()

        let text = "\(Int(selection.width)) × \(Int(selection.height)) pt" as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium),
            .foregroundColor: NSColor.white
        ]
        let size = text.size(withAttributes: attributes)
        let label = CGRect(
            x: min(max(selection.minX, 4), max(4, bounds.maxX - size.width - 20)),
            y: min(max(selection.minY - size.height - 16, 4), bounds.maxY - size.height - 12),
            width: size.width + 16,
            height: size.height + 8
        )
        NSColor.black.withAlphaComponent(0.8).setFill()
        NSBezierPath(roundedRect: label, xRadius: 5, yRadius: 5).fill()
        text.draw(at: CGPoint(x: label.minX + 8, y: label.minY + 4), withAttributes: attributes)
    }

    override func mouseDown(with event: NSEvent) {
        startPoint = clamped(event.locationInWindow)
        selection = .zero
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let startPoint else { return }
        let current = clamped(event.locationInWindow)
        selection = CGRect(
            x: min(startPoint.x, current.x), y: min(startPoint.y, current.y),
            width: abs(current.x - startPoint.x), height: abs(current.y - startPoint.y)
        )
        needsDisplay = true
    }

    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        onFinish?(selection.width >= 1 && selection.height >= 1 ? selection : nil)
    }

    override func rightMouseDown(with event: NSEvent) { onFinish?(nil) }
    override func cancelOperation(_ sender: Any?) { onFinish?(nil) }
    override func keyDown(with event: NSEvent) {
        if HotkeyConfig.isCancelKey(event.keyCode) { onFinish?(nil) }
    }

    private func clamped(_ point: CGPoint) -> CGPoint {
        CGPoint(
            x: min(max(point.x.rounded(), bounds.minX), bounds.maxX),
            y: min(max(point.y.rounded(), bounds.minY), bounds.maxY)
        )
    }
}
