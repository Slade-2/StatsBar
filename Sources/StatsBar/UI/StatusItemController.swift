import AppKit
import Combine
import SwiftUI

@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    private let monitor: SystemMonitor
    private let settingsStore: SettingsStore
    private let openSettings: () -> Void

    private var statusItems: [MonitorMetric: NSStatusItem] = [:]
    private var popovers: [MonitorMetric: NSPopover] = [:]
    private var currentPopoverMetric: MonitorMetric?
    private var cancellables = Set<AnyCancellable>()
    private var previousLayout: StatusBarLayout?
    private var statusImageKeys: [MonitorMetric: String] = [:]
    private var statusImages: [MonitorMetric: NSImage] = [:]

    init(
        monitor: SystemMonitor,
        settingsStore: SettingsStore,
        openSettings: @escaping () -> Void
    ) {
        self.monitor = monitor
        self.settingsStore = settingsStore
        self.openSettings = openSettings
        super.init()

        bind()
    }

    private func bind() {
        monitor.$metrics
            .sink { [weak self] metrics in
                self?.updateStatusItems(with: metrics)
            }
            .store(in: &cancellables)

        settingsStore.$settings
            .sink { [weak self] settings in
                self?.apply(settings)
            }
            .store(in: &cancellables)
    }

    private func apply(_ settings: AppSettings) {
        let layout = StatusBarLayout(
            metrics: settings.orderedEnabledMetrics,
            spacing: settings.iconSpacing
        )

        if previousLayout?.metrics != layout.metrics {
            rebuildStatusItems(using: settings)
        } else if previousLayout?.spacing != layout.spacing {
            updateStatusItemLengths(
                metrics: layout.metrics,
                spacing: layout.spacing
            )
            previousLayout = layout
        }
        updateProcessSampling(for: currentPopoverMetric, settings: settings)
    }

    private func updateStatusItemLengths(
        metrics: [MonitorMetric],
        spacing: Double
    ) {
        for metric in metrics {
            let extraSpacing = metric == metrics.last ? 0 : spacing
            statusItems[metric]?.length = statusContentWidth(for: metric) + CGFloat(extraSpacing)
        }
    }

    private func rebuildStatusItems(using settings: AppSettings) {
        monitor.setProcessSamplingEnabled(false)
        currentPopoverMetric = nil

        for item in statusItems.values {
            NSStatusBar.system.removeStatusItem(item)
        }
        statusItems.removeAll()
        popovers.removeAll()

        let metrics = settings.orderedEnabledMetrics
        for (index, metric) in metrics.enumerated() {
            let extraSpacing = metric == metrics.last ? 0 : settings.iconSpacing
            let statusItem = makeStatusItem(
                for: metric,
                index: index,
                extraSpacing: extraSpacing
            )
            statusItems[metric] = statusItem
            popovers[metric] = makePopover(for: metric)
        }

        previousLayout = StatusBarLayout(
            metrics: metrics,
            spacing: settings.iconSpacing
        )
        updateStatusItems(with: monitor.metrics)
    }

    private func makeStatusItem(
        for metric: MonitorMetric,
        index: Int,
        extraSpacing: Double
    ) -> NSStatusItem {
        let contentWidth = statusContentWidth(for: metric)
        let statusItem = NSStatusBar.system.statusItem(
            withLength: contentWidth + CGFloat(extraSpacing)
        )
        guard let button = statusItem.button else { return statusItem }

        button.target = self
        button.action = #selector(statusItemClicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.tag = index
        button.image = nil
        button.title = ""
        button.alignment = .center
        button.toolTip = "StatsBar \(metric.title)"
        configureAppearance(of: button, for: metric)

        return statusItem
    }

    private func configureAppearance(
        of button: NSStatusBarButton,
        for metric: MonitorMetric
    ) {
        button.image = nil
        button.imagePosition = .imageOnly
        button.imageHugsTitle = false
        button.imageScaling = .scaleProportionallyDown
        button.font = statusFont(for: metric)
    }

    private func makePopover(for metric: MonitorMetric) -> NSPopover {
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        let rootView = MetricDetailView(
            monitor: monitor,
            settingsStore: settingsStore,
            metric: metric,
            openSettings: openSettings,
            quit: {
                NSApplication.shared.terminate(nil)
            }
        )
        let hostingController = NSHostingController(rootView: rootView)
        hostingController.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hostingController
        return popover
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        guard let metric = metric(for: sender.tag) else { return }

        if NSApplication.shared.currentEvent?.type == .rightMouseUp {
            showContextMenu(for: metric, relativeTo: sender)
        } else {
            togglePopover(for: metric, relativeTo: sender)
        }
    }

    private func togglePopover(
        for metric: MonitorMetric,
        relativeTo button: NSStatusBarButton
    ) {
        guard let popover = popovers[metric] else { return }

        if popover.isShown {
            popover.performClose(nil)
            return
        }

        if let currentPopoverMetric,
           let currentPopover = popovers[currentPopoverMetric],
           currentPopover.isShown {
            currentPopover.performClose(nil)
        }

        self.currentPopoverMetric = metric
        updateProcessSampling(for: metric, settings: settingsStore.settings)
        popover.show(
            relativeTo: popoverAnchorRect(in: button),
            of: button,
            preferredEdge: preferredEdge(for: button)
        )
        popover.contentViewController?.view.window?.makeKey()
    }

    private func showContextMenu(
        for metric: MonitorMetric,
        relativeTo button: NSStatusBarButton
    ) {
        let menu = NSMenu()

        let settingsItem = NSMenuItem(
            title: "设置…",
            action: #selector(openSettingsFromMenu),
            keyEquivalent: ","
        )
        settingsItem.target = self
        menu.addItem(settingsItem)
        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "退出 StatsBar",
            action: #selector(quitFromMenu),
            keyEquivalent: "q"
        )
        quitItem.target = self
        menu.addItem(quitItem)

        button.toolTip = "StatsBar \(metric.title)"
        if let event = NSApplication.shared.currentEvent {
            NSMenu.popUpContextMenu(menu, with: event, for: button)
        }
    }

    @objc private func openSettingsFromMenu() {
        openSettings()
    }

    @objc private func quitFromMenu() {
        NSApplication.shared.terminate(nil)
    }

    private func updateStatusItems(with metrics: SystemMetrics) {
        for (metric, statusItem) in statusItems {
            guard let button = statusItem.button else { continue }

            switch metric {
            case .cpu:
                let value = metrics.cpu.map {
                    ByteFormatting.percentage($0.total)
                } ?? "--"
                button.image = metricStatusImage(metric: metric, value: value)
                updateAccessibility(for: button, metric: metric, value: "CPU \(value)")
            case .memory:
                let value = metrics.memory.map {
                    ByteFormatting.percentage($0.usage)
                } ?? "--"
                button.image = metricStatusImage(metric: metric, value: value)
                updateAccessibility(for: button, metric: metric, value: "内存 \(value)")
            case .disk:
                let value = metrics.disk.map {
                    ByteFormatting.percentage($0.usage)
                } ?? "--"
                button.image = metricStatusImage(metric: metric, value: value)
                updateAccessibility(for: button, metric: metric, value: "硬盘 \(value)")
            case .network:
                let download = ByteFormatting.compactStatusRate(
                    metrics.network?.downloadBytesPerSecond ?? 0
                )
                let upload = ByteFormatting.compactStatusRate(
                    metrics.network?.uploadBytesPerSecond ?? 0
                )
                button.image = networkStatusImage(download: download, upload: upload)
                updateAccessibility(
                    for: button,
                    metric: metric,
                    value: "下载 \(ByteFormatting.statusRate(metrics.network?.downloadBytesPerSecond ?? 0))，上传 \(ByteFormatting.statusRate(metrics.network?.uploadBytesPerSecond ?? 0))"
                )
            }
        }
    }

    private func metricStatusImage(metric: MonitorMetric, value: String) -> NSImage {
        cachedStatusImage(for: metric, key: value) {
            let font = statusFont(for: metric)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: NSColor.black
            ]
            let text = value as NSString
            let textSize = text.size(withAttributes: attributes)
            let iconSize = NSSize(width: 13, height: 13)
            let iconGap: CGFloat = 3
            let imageSize = NSSize(
                width: iconSize.width + iconGap + ceil(textSize.width),
                height: 16
            )
            let symbol = NSImage(
                systemSymbolName: metric.symbolName,
                accessibilityDescription: metric.title
            )?.withSymbolConfiguration(
                NSImage.SymbolConfiguration(pointSize: 11, weight: .medium)
            )

            return templateImage(size: imageSize) { _ in
                symbol?.draw(
                    in: NSRect(
                        x: 0,
                        y: (imageSize.height - iconSize.height) / 2,
                        width: iconSize.width,
                        height: iconSize.height
                    ),
                    from: .zero,
                    operation: .sourceOver,
                    fraction: 1,
                    respectFlipped: false,
                    hints: nil
                )
                text.draw(
                    at: NSPoint(
                        x: iconSize.width + iconGap,
                        y: (imageSize.height - textSize.height) / 2
                    ),
                    withAttributes: attributes
                )
                return true
            }
        }
    }

    private func networkStatusImage(download: String, upload: String) -> NSImage {
        cachedStatusImage(for: .network, key: "\(download)\n\(upload)") {
            let font = statusFont(for: .network)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: NSColor.black
            ]
            let top = "↓\(download)" as NSString
            let bottom = "↑\(upload)" as NSString
            let textWidth = ceil(
                max(
                    top.size(withAttributes: attributes).width,
                    bottom.size(withAttributes: attributes).width
                )
            )
            let iconSize = NSSize(width: 12, height: 12)
            let iconGap: CGFloat = 3
            let lineHeight: CGFloat = 10
            let imageSize = NSSize(
                width: iconSize.width + iconGap + textWidth,
                height: lineHeight * 2
            )
            let symbol = NSImage(
                systemSymbolName: MonitorMetric.network.symbolName,
                accessibilityDescription: MonitorMetric.network.title
            )?.withSymbolConfiguration(
                NSImage.SymbolConfiguration(pointSize: 10, weight: .medium)
            )

            return templateImage(size: imageSize) { _ in
                symbol?.draw(
                    in: NSRect(
                        x: 0,
                        y: (imageSize.height - iconSize.height) / 2,
                        width: iconSize.width,
                        height: iconSize.height
                    ),
                    from: .zero,
                    operation: .sourceOver,
                    fraction: 1,
                    respectFlipped: false,
                    hints: nil
                )

                let textX = iconSize.width + iconGap
                top.draw(
                    at: NSPoint(x: textX, y: lineHeight),
                    withAttributes: attributes
                )
                bottom.draw(
                    at: NSPoint(x: textX, y: 0),
                    withAttributes: attributes
                )
                return true
            }
        }
    }

    private func cachedStatusImage(
        for metric: MonitorMetric,
        key: String,
        makeImage: () -> NSImage
    ) -> NSImage {
        if statusImageKeys[metric] == key,
           let image = statusImages[metric] {
            return image
        }

        let image = makeImage()
        statusImageKeys[metric] = key
        statusImages[metric] = image
        return image
    }

    private func templateImage(
        size: NSSize,
        drawingHandler: @escaping (NSRect) -> Bool
    ) -> NSImage {
        let image = NSImage(size: size, flipped: false, drawingHandler: drawingHandler)
        image.isTemplate = true
        return image
    }

    private func updateAccessibility(
        for button: NSStatusBarButton,
        metric: MonitorMetric,
        value: String
    ) {
        button.toolTip = "StatsBar \(metric.title)：\(value)"
        button.setAccessibilityLabel(metric.title)
        button.setAccessibilityValue(value)
    }

    func popoverDidClose(_ notification: Notification) {
        guard let closedPopover = notification.object as? NSPopover,
              let metric = popovers.first(where: { $0.value === closedPopover })?.key,
              currentPopoverMetric == metric else {
            return
        }

        currentPopoverMetric = nil
        monitor.setProcessSamplingEnabled(false)
    }

    private func updateProcessSampling(
        for metric: MonitorMetric?,
        settings: AppSettings
    ) {
        let needsProcesses: Bool
        switch metric {
        case .cpu:
            needsProcesses = settings.cpu.showTopProcesses
        case .memory:
            needsProcesses = settings.memory.showTopProcesses
        case .disk, .network, nil:
            needsProcesses = false
        }
        monitor.setProcessSamplingEnabled(needsProcesses)
    }

    private func metric(for tag: Int) -> MonitorMetric? {
        let metrics = settingsStore.settings.orderedEnabledMetrics
        guard metrics.indices.contains(tag) else { return nil }
        return metrics[tag]
    }

    private func statusContentWidth(for _: MonitorMetric) -> CGFloat {
        50
    }

    private func statusFont(for metric: MonitorMetric) -> NSFont {
        metric == .network
            ? .monospacedDigitSystemFont(ofSize: 9, weight: .medium)
            : .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
    }

    private func preferredEdge(for button: NSStatusBarButton) -> NSRectEdge {
        button.isFlipped ? .maxY : .minY
    }

    private func popoverAnchorRect(in button: NSStatusBarButton) -> NSRect {
        let anchorX = min(
            max(button.bounds.midX - 0.5, button.bounds.minX),
            button.bounds.maxX - 1
        )
        let visualBottomY = button.isFlipped
            ? button.bounds.maxY - 1
            : button.bounds.minY

        return NSRect(x: anchorX, y: visualBottomY, width: 1, height: 1)
    }
}

private struct StatusBarLayout: Equatable {
    let metrics: [MonitorMetric]
    let spacing: Double
}
