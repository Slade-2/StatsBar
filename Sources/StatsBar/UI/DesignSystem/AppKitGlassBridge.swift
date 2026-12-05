import AppKit

/// Dual-path AppKit Liquid Glass factory for floating panels, screenshot toolbars,
/// HUDs, magnifiers, and popover chrome.
/// - macOS 26+: uses native `NSGlassEffectView` / `NSGlassEffectContainerView`
///   (plus `effectIsInteractive` on macOS 27+).
/// - macOS 14–15: falls back to `SpecularVisualEffectView` with adaptive
///   specular rim lighting and vibrancy.
@MainActor
enum AppKitGlass {
    enum Style {
        case regular
        case clear
    }

    /// Creates a Liquid Glass surface view. Embed child content using
    /// `AppKitGlass.setContent(_:in:)` rather than `addSubview(_:)` so
    /// `NSGlassEffectView` preserves guaranteed z-order.
    static func makeSurface(
        frame: NSRect = .zero,
        cornerRadius: CGFloat,
        style: Style = .regular,
        tint: NSColor? = nil,
        interactive: Bool = false,
        fallbackMaterial: NSVisualEffectView.Material = .popover,
        cursor: NSCursor? = nil
    ) -> NSView {
        if #available(macOS 26.0, *) {
            let glass = CursorGlassEffectView(frame: frame)
            glass.cursorOverride = cursor
            glass.cornerRadius = cornerRadius
            glass.style = style == .clear ? .clear : .regular
            glass.tintColor = tint
            if #available(macOS 27.0, *) {
                glass.effectIsInteractive = interactive
            }
            return glass
        }

        let effect = SpecularVisualEffectView(frame: frame)
        effect.cursorOverride = cursor
        effect.material = fallbackMaterial
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.cornerRadius = cornerRadius
        effect.tintColor = tint
        return effect
    }

    /// Creates a Liquid Glass container view that merges/batches descendant
    /// `NSGlassEffectView` panels on macOS 26+.
    static func makeContainer(frame: NSRect = .zero, spacing: CGFloat = 0) -> NSView {
        if #available(macOS 26.0, *) {
            let container = NSGlassEffectContainerView(frame: frame)
            container.spacing = spacing
            return container
        }
        return NSView(frame: frame)
    }

    /// Creates a passthrough Liquid Glass container whose empty regions never
    /// intercept pointer events, suitable for hosting floating toolbars over
    /// an interactive canvas.
    static func makePassthroughContainer(frame: NSRect = .zero, spacing: CGFloat = 0) -> NSView {
        if #available(macOS 26.0, *) {
            let container = PassthroughGlassContainerView(frame: frame)
            container.spacing = spacing
            return container
        }
        return PassthroughOverlayHostView(frame: frame)
    }

    /// Safely embeds a content view inside a surface returned by `makeSurface`
    /// or `makeContainer`.
    static func setContent(_ content: NSView, in surface: NSView) {
        if #available(macOS 26.0, *) {
            if let glass = surface as? NSGlassEffectView {
                glass.contentView = content
                return
            }
            if let container = surface as? NSGlassEffectContainerView {
                container.contentView = content
                return
            }
        }

        for existing in surface.subviews {
            existing.removeFromSuperview()
        }
        content.translatesAutoresizingMaskIntoConstraints = false
        surface.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: surface.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: surface.trailingAnchor),
            content.topAnchor.constraint(equalTo: surface.topAnchor),
            content.bottomAnchor.constraint(equalTo: surface.bottomAnchor)
        ])
    }

    /// Updates corner radius on either native `NSGlassEffectView` or fallback view.
    static func setCornerRadius(_ radius: CGFloat, on surface: NSView) {
        if #available(macOS 26.0, *), let glass = surface as? NSGlassEffectView {
            glass.cornerRadius = radius
            return
        }
        if let effect = surface as? SpecularVisualEffectView {
            effect.cornerRadius = radius
            return
        }
        surface.wantsLayer = true
        surface.layer?.cornerRadius = radius
        surface.layer?.masksToBounds = true
    }

    /// Updates tint color on either native `NSGlassEffectView` or fallback view.
    static func setTint(_ color: NSColor?, on surface: NSView) {
        if #available(macOS 26.0, *), let glass = surface as? NSGlassEffectView {
            glass.tintColor = color
            return
        }
        if let effect = surface as? SpecularVisualEffectView {
            effect.tintColor = color
        }
    }
}

/// Thin `NSGlassEffectView` subclass preserving optional cursor rects (e.g.
/// keeping an arrow cursor over floating screenshot toolbars).
@available(macOS 26.0, *)
@MainActor
private final class CursorGlassEffectView: NSGlassEffectView {
    var cursorOverride: NSCursor?

    override func resetCursorRects() {
        super.resetCursorRects()
        if let cursorOverride {
            addCursorRect(bounds, cursor: cursorOverride)
        }
    }
}

/// Passthrough `NSGlassEffectContainerView` that only hits visible interactive
/// descendants inside its `contentView` so empty canvas areas stay transparent to events.
@available(macOS 26.0, *)
@MainActor
private final class PassthroughGlassContainerView: NSGlassEffectContainerView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        if hit === self || hit === contentView {
            return nil
        }
        return hit
    }
}

/// Flipped transparent host view for positioning floating panels over a flipped overlay.
@MainActor
final class PassthroughOverlayHostView: NSView {
    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return hit === self ? nil : hit
    }
}

/// macOS 14–15 fallback glass view featuring continuous rounded corners,
/// adaptive tint wash, and a crisp specular rim border.
@MainActor
final class SpecularVisualEffectView: NSVisualEffectView {
    var cursorOverride: NSCursor?
    var cornerRadius: CGFloat = GlassRadius.toolbar {
        didSet { updateLayerAppearance() }
    }
    var tintColor: NSColor? {
        didSet { updateLayerAppearance() }
    }

    private let tintLayer = CALayer()
    private let borderLayer = CAShapeLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerCurve = .continuous
        tintLayer.zPosition = 0
        borderLayer.fillColor = nil
        borderLayer.lineWidth = 1
        borderLayer.zPosition = 1000
        layer?.addSublayer(tintLayer)
        layer?.addSublayer(borderLayer)
        updateLayerAppearance()
    }

    required init?(coder: NSCoder) { nil }

    override func resetCursorRects() {
        super.resetCursorRects()
        if let cursorOverride {
            addCursorRect(bounds, cursor: cursorOverride)
        }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tintLayer.frame = bounds
        let inset = bounds.insetBy(dx: 0.5, dy: 0.5)
        borderLayer.frame = bounds
        borderLayer.path = CGPath(
            roundedRect: inset,
            cornerWidth: min(cornerRadius, inset.width / 2),
            cornerHeight: min(cornerRadius, inset.height / 2),
            transform: nil
        )
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateLayerAppearance()
    }

    private func updateLayerAppearance() {
        guard let layer else { return }
        layer.cornerRadius = cornerRadius
        let isDark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        effectiveAppearance.performAsCurrentDrawingAppearance {
            if let tintColor {
                tintLayer.backgroundColor = tintColor.withAlphaComponent(isDark ? 0.16 : 0.10).cgColor
            } else {
                tintLayer.backgroundColor = nil
            }
            borderLayer.strokeColor = (isDark
                ? NSColor.white.withAlphaComponent(0.20)
                : NSColor.black.withAlphaComponent(0.10)).cgColor
        }
    }
}
