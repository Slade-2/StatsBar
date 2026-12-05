import AppKit

/// Shared wheel stepping for size controls and hover candidate hierarchy.
struct ScreenshotScrollSteps {
    private var accumulated: CGFloat = 0
    mutating func step(_ event: NSEvent) -> Int {
        let unit: CGFloat = event.hasPreciseScrollingDeltas ? 10 : 1
        accumulated += event.scrollingDeltaY
        let steps = max(-1, min(1, Int(accumulated / unit)))
        if steps != 0 { accumulated = accumulated.truncatingRemainder(dividingBy: unit) }
        return steps
    }
    mutating func reset() { accumulated = 0 }
}

/// One point per wheel detent. Precise deltas accumulate to a threshold, with
/// at most one step per event; the one-shot quiet-period job groups undo.
@MainActor
final class AnnotationThicknessControl: NSControl {
    var onBegin: (() -> Void)?
    var onChange: ((CGFloat) -> Void)?
    var onEnd: (() -> Void)?
    private(set) var value: CGFloat = 3
    private var range: ClosedRange<CGFloat> = 1...20
    private var tool = AnnotationTool.arrow
    private var selectionID: UUID?
    private var redactionMode = AnnotationRedactionMode.mosaic
    private var wheel = ScreenshotScrollSteps()
    private var scrolling = false
    private var endWork: DispatchWorkItem?
    private var hoverArea: NSTrackingArea?
    private var hovered = false

    init() {
        super.init(frame: .zero)
        toolTip = "悬停滚轮调整，每格 1pt"
        setAccessibilityLabel("粗细，滚轮每格调整1pt")
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 128).isActive = true
        heightAnchor.constraint(equalToConstant: 28).isActive = true
    }

    required init?(coder: NSCoder) { nil }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        hoverArea = area
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
    override func cursorUpdate(with event: NSEvent) { NSCursor.arrow.set() }
    override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }

    func configure(
        tool: AnnotationTool,
        value: CGFloat,
        range: ClosedRange<CGFloat>,
        redactionMode: AnnotationRedactionMode = .mosaic,
        selectionID: UUID? = nil
    ) {
        if self.tool != tool || self.redactionMode != redactionMode || self.selectionID != selectionID || self.value != value {
            finishInteraction()
        }
        self.selectionID = selectionID
        self.redactionMode = redactionMode
        self.tool = tool
        self.range = range
        self.value = value
        setAccessibilityValue("\(Int(value)) pt")
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let capsuleRect = bounds.insetBy(dx: 0.5, dy: 0.5)
        let radius = capsuleRect.height / 2
        let bgPath = NSBezierPath(roundedRect: capsuleRect, xRadius: radius, yRadius: radius)
        NSColor.labelColor.withAlphaComponent(hovered ? 0.12 : 0.075).setFill()
        bgPath.fill()
        NSColor.labelColor.withAlphaComponent(hovered ? 0.22 : 0.12).setStroke()
        bgPath.lineWidth = 0.6
        bgPath.stroke()

        let ink = isEnabled ? NSColor.labelColor : .disabledControlTextColor
        ink.setFill()
        ink.setStroke()

        if tool == .text {
            ("Aa" as NSString).draw(at: CGPoint(x: 11, y: 4), withAttributes: [
                .font: NSFont.systemFont(ofSize: 16, weight: .medium),
                .foregroundColor: ink
            ])
        } else if tool == .mosaic {
            if redactionMode == .mosaic {
                let block = min(9, max(2, value / 2))
                NSBezierPath(rect: CGRect(x: 13, y: 8, width: block, height: block)).fill()
                NSBezierPath(rect: CGRect(x: 14 + block, y: 9 + block, width: block, height: block)).fill()
            } else {
                NSGraphicsContext.saveGraphicsState()
                let shadow = NSShadow()
                shadow.shadowColor = ink
                shadow.shadowBlurRadius = min(9, value)
                shadow.shadowOffset = .zero
                shadow.set()
                NSBezierPath(ovalIn: CGRect(x: 20, y: 10, width: 8, height: 8)).fill()
                NSGraphicsContext.restoreGraphicsState()
            }
        } else {
            let line = NSBezierPath()
            line.move(to: CGPoint(x: 12, y: bounds.midY))
            line.line(to: CGPoint(x: 38, y: bounds.midY))
            line.lineWidth = min(13, max(1, value))
            line.lineCapStyle = .round
            line.stroke()
        }

        ("\(Int(value)) pt" as NSString).draw(at: CGPoint(x: 48, y: 6), withAttributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 12.5, weight: .medium),
            .foregroundColor: ink
        ])

        if let chevron = NSImage(systemSymbolName: "chevron.up.chevron.down", accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 9.5, weight: .semibold)) {
            let rect = CGRect(x: bounds.maxX - 19, y: (bounds.height - 12) / 2, width: 10, height: 12)
            NSGraphicsContext.saveGraphicsState()
            chevron.draw(in: rect, from: .zero, operation: .sourceOver, fraction: isEnabled ? 0.55 : 0.25)
            NSGraphicsContext.restoreGraphicsState()
        }
    }

    override func scrollWheel(with event: NSEvent) {
        guard isEnabled else { return }
        let steps = wheel.step(event)
        if steps != 0 {
            let next = min(max(value + CGFloat(steps), range.lowerBound), range.upperBound)
            if next != value {
                if !scrolling { scrolling = true; onBegin?() }
                value = next
                onChange?(next)
                setAccessibilityValue("\(Int(value)) pt")
                needsDisplay = true
            }
        }
        endWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.finishInteraction() }
        endWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: work)
    }

    func finishInteraction() {
        endWork?.cancel()
        endWork = nil
        wheel.reset()
        if scrolling { scrolling = false; onEnd?() }
    }

    func releaseResources() {
        finishInteraction()
        onBegin = nil
        onChange = nil
        onEnd = nil
    }
}
