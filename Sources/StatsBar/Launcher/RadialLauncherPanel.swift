import AppKit
import SwiftUI

final class RadialLauncherPanel: NSPanel {
    override init(contentRect: NSRect, styleMask style: NSWindow.StyleMask, backing backingStoreType: NSWindow.BackingStoreType, defer flag: Bool) {
        super.init(contentRect: contentRect, styleMask: [.borderless, .nonactivatingPanel], backing: backingStoreType, defer: flag)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false // Shadow handled by Liquid Glass / SwiftUI
        level = .popUpMenu
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        acceptsMouseMovedEvents = true // Crucial for hover tracking
    }

    override var canBecomeKey: Bool { true }
}

@MainActor
final class RadialLauncherPanelController: NSObject {
    private var panel: RadialLauncherPanel?
    private let store: RadialLauncherStore
    // Set panel size large enough so shadows, strokes, and infinite hover tracking never clip.
    private let panelSize: CGFloat = 3000
    // Keep the visible ring (outerRadius 145 + breathing room) fully inside the active screen.
    private let edgeMargin: CGFloat = 169

    init(settingsStore: SettingsStore) {
        store = RadialLauncherStore(settingsStore: settingsStore)
        super.init()
    }

    func show() {
        store.refresh()

        let center = clampedRingCenter(for: NSEvent.mouseLocation)
        let rect = NSRect(
            x: center.x - panelSize / 2,
            y: center.y - panelSize / 2,
            width: panelSize,
            height: panelSize
        )

        let p = panel ?? RadialLauncherPanel(
            contentRect: rect,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        panel = p

        p.setFrame(rect, display: true)
        p.contentView = NSHostingView(rootView: RadialLauncherMenuView(store: store))
        p.orderFrontRegardless()
        p.makeKey()
    }

    func dismissAndLaunch() {
        store.launchHovered { [weak self] in
            self?.panel?.orderOut(nil)
        }
    }

    func hide() {
        panel?.orderOut(nil)
    }

    /// Clamps the ring center inside the active screen's visibleFrame so
    /// invoking the launcher near display edges never cuts off the ring.
    private func clampedRingCenter(for pointer: NSPoint) -> NSPoint {
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main else {
            return pointer
        }
        let visible = screen.visibleFrame
        let minX = visible.minX + edgeMargin
        let maxX = visible.maxX - edgeMargin
        let minY = visible.minY + edgeMargin
        let maxY = visible.maxY - edgeMargin

        let clampedX = minX <= maxX ? min(max(pointer.x, minX), maxX) : visible.midX
        let clampedY = minY <= maxY ? min(max(pointer.y, minY), maxY) : visible.midY
        return NSPoint(x: clampedX, y: clampedY)
    }
}
