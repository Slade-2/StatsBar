import AppKit

/// Shared Liquid Glass capsule chrome for the static screenshot toolbar,
/// annotation options bar, and live scroll capture control bar.
@MainActor
class ScreenshotMenuView: NSView {
    private let glassSurface: NSView
    let contentContainer = NSView()
    private let usesCapsuleRadius: Bool

    init(frame: NSRect = .zero, cornerRadius: CGFloat? = nil, interactive: Bool = true) {
        self.usesCapsuleRadius = cornerRadius == nil
        let initialRadius = cornerRadius ?? 22
        self.glassSurface = AppKitGlass.makeSurface(
            frame: CGRect(origin: .zero, size: frame.size),
            cornerRadius: initialRadius,
            style: .regular,
            interactive: interactive,
            fallbackMaterial: .popover,
            cursor: .arrow
        )
        super.init(frame: frame)
        glassSurface.translatesAutoresizingMaskIntoConstraints = false
        addSubview(glassSurface)
        NSLayoutConstraint.activate([
            glassSurface.leadingAnchor.constraint(equalTo: leadingAnchor),
            glassSurface.trailingAnchor.constraint(equalTo: trailingAnchor),
            glassSurface.topAnchor.constraint(equalTo: topAnchor),
            glassSurface.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        AppKitGlass.setContent(contentContainer, in: glassSurface)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        if usesCapsuleRadius, bounds.height > 0 {
            AppKitGlass.setCornerRadius(bounds.height / 2, on: glassSurface)
        }
    }

    override func resetCursorRects() {
        addCursorRect(bounds, cursor: .arrow)
    }
}

@MainActor
final class ScreenshotToolbarButton: NSButton {
    var isSelectedTool = false {
        didSet {
            if oldValue != isSelectedTool { needsDisplay = true }
        }
    }
    var isPrimaryAction = false {
        didSet {
            if oldValue != isPrimaryAction {
                contentTintColor = isPrimaryAction ? .white : .labelColor
                needsDisplay = true
            }
        }
    }

    private var hoverArea: NSTrackingArea?
    private var hovered = false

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
        if let window {
            hovered = bounds.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
        }
        needsDisplay = true
    }

    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
    override func cursorUpdate(with event: NSEvent) { NSCursor.arrow.set() }
    override func mouseEntered(with event: NSEvent) { hovered = true; needsDisplay = true }
    override func mouseExited(with event: NSEvent) { hovered = false; needsDisplay = true }
    override func highlight(_ flag: Bool) { super.highlight(flag); needsDisplay = true }

    override func draw(_ dirtyRect: NSRect) {
        let pillRect = bounds.insetBy(dx: 1, dy: 1)
        let radius = min(pillRect.width, pillRect.height) / 2
        let path = NSBezierPath(roundedRect: pillRect, xRadius: radius, yRadius: radius)

        if isPrimaryAction {
            let alpha: CGFloat = !isEnabled ? 0.35 : (isHighlighted ? 0.80 : (hovered ? 1.0 : 0.90))
            NSColor.controlAccentColor.withAlphaComponent(alpha).setFill()
            path.fill()
            NSColor.white.withAlphaComponent(0.28).setStroke()
            path.lineWidth = 0.75
            path.stroke()
        } else if isSelectedTool && isEnabled {
            let fillAlpha: CGFloat = isHighlighted ? 0.32 : (hovered ? 0.26 : 0.20)
            NSColor.controlAccentColor.withAlphaComponent(fillAlpha).setFill()
            path.fill()
            NSColor.controlAccentColor.withAlphaComponent(0.55).setStroke()
            path.lineWidth = 0.75
            path.stroke()
        } else if isEnabled && (hovered || isHighlighted) {
            NSColor.labelColor.withAlphaComponent(isHighlighted ? 0.20 : 0.11).setFill()
            path.fill()
        }

        super.draw(dirtyRect)
    }
}
