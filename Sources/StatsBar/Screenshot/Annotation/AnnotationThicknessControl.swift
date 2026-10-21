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

    init() {
        super.init(frame: .zero)
        toolTip = "悬停滚轮调整，每格 1pt"
        setAccessibilityLabel("粗细，滚轮每格调整1pt")
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        translatesAutoresizingMaskIntoConstraints = false
        widthAnchor.constraint(equalToConstant: 126).isActive = true
        heightAnchor.constraint(equalToConstant: 30).isActive = true
    }

    required init?(coder: NSCoder) { nil }

    func configure(tool: AnnotationTool, value: CGFloat, range: ClosedRange<CGFloat>, redactionMode: AnnotationRedactionMode = .mosaic, selectionID: UUID? = nil) {
        if self.tool != tool || self.redactionMode != redactionMode || self.selectionID != selectionID || self.value != value {
            finishInteraction()
        }
        self.selectionID = selectionID
        self.redactionMode = redactionMode
        self.tool = tool; self.range = range; self.value = value
        setAccessibilityValue("\(Int(value)) pt")
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        NSColor.quaternaryLabelColor.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 5, yRadius: 5).fill()
        let ink = isEnabled ? NSColor.labelColor : .disabledControlTextColor
        ink.setFill(); ink.setStroke()
        if tool == .text {
            ("Aa" as NSString).draw(at: CGPoint(x: 9, y: 5), withAttributes: [.font: NSFont.systemFont(ofSize: 17), .foregroundColor: ink])
        } else if tool == .mosaic {
            if redactionMode == .mosaic {
                let block = min(10, max(2, value / 2))
                NSBezierPath(rect: CGRect(x: 11, y: 9, width: block, height: block)).fill()
                NSBezierPath(rect: CGRect(x: 12 + block, y: 10 + block, width: block, height: block)).fill()
            } else {
                NSGraphicsContext.saveGraphicsState()
                let shadow = NSShadow(); shadow.shadowColor = ink; shadow.shadowBlurRadius = min(10, value)
                shadow.shadowOffset = .zero; shadow.set()
                NSBezierPath(ovalIn: CGRect(x: 19, y: 11, width: 8, height: 8)).fill()
                NSGraphicsContext.restoreGraphicsState()
            }
        } else {
            let line = NSBezierPath()
            line.move(to: CGPoint(x: 10, y: bounds.midY)); line.line(to: CGPoint(x: 37, y: bounds.midY))
            line.lineWidth = min(14, max(1, value)); line.lineCapStyle = .round; line.stroke()
        }
        ("\(Int(value)) pt" as NSString).draw(at: CGPoint(x: 48, y: 7), withAttributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium), .foregroundColor: ink])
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
        endWork?.cancel(); endWork = nil
        wheel.reset()
        if scrolling { scrolling = false; onEnd?() }
    }

    func releaseResources() {
        finishInteraction()
        onBegin = nil; onChange = nil; onEnd = nil
    }
}
