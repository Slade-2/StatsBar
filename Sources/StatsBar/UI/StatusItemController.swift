import AppKit
import Combine
import SwiftUI

@MainActor
final class StatusItemController: NSObject {
    private let metricFont = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    private let networkFont = NSFont.monospacedDigitSystemFont(ofSize: 9, weight: .medium)
    private let statusItemWidth: CGFloat = 260
    private lazy var cpuMetric = StatusMetricView(
        symbolName: "cpu",
        accessibilityLabel: "CPU",
        font: metricFont
    )
    private lazy var memoryMetric = StatusMetricView(
        symbolName: "memorychip",
        accessibilityLabel: "内存",
        font: metricFont
    )
    private lazy var diskMetric = StatusMetricView(
        symbolName: "internaldrive",
        accessibilityLabel: "磁盘",
        font: metricFont
    )
    private let uploadLabel = StatusMetricTextField(labelWithString: "")
    private let downloadLabel = StatusMetricTextField(labelWithString: "")
    private lazy var networkStack = StatusStackView(views: [uploadLabel, downloadLabel])
    private lazy var statusStack = StatusStackView(
        views: [cpuMetric, memoryMetric, diskMetric, networkStack]
    )
    private let monitor: SystemMonitor
    private let statusItem: NSStatusItem
    private let popover = NSPopover()
    private var cancellable: AnyCancellable?

    init(monitor: SystemMonitor) {
        self.monitor = monitor
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        super.init()

        configureStatusItem()
        configurePopover()

        cancellable = monitor.$metrics.sink { [weak self] metrics in
            self?.updateStatusItem(with: metrics)
        }
    }

    @objc private func togglePopover(_ sender: Any?) {
        guard let button = statusItem.button else { return }

        if popover.isShown {
            popover.performClose(sender)
        } else {
            let anchorRect = popoverAnchorRect(in: button)
            popover.show(
                relativeTo: anchorRect,
                of: button,
                preferredEdge: preferredEdge(for: button)
            )
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    private func configureStatusItem() {
        guard let button = statusItem.button else { return }
        button.target = self
        button.action = #selector(togglePopover(_:))
        button.image = nil
        button.alignment = .left
        button.toolTip = "StatsBar 系统监控"
        configureStatusContent()
        statusItem.length = statusItemWidth
        updateStatusItem(with: monitor.metrics)
    }

    private func configureStatusContent() {
        configure(uploadLabel, font: networkFont, width: 58)
        configure(downloadLabel, font: networkFont, width: 58)

        networkStack.orientation = .vertical
        networkStack.alignment = .leading
        networkStack.distribution = .fillEqually
        networkStack.spacing = 0

        statusStack.orientation = .horizontal
        statusStack.alignment = .centerY
        statusStack.distribution = .fill
        statusStack.spacing = 8
        statusStack.translatesAutoresizingMaskIntoConstraints = false

        guard let button = statusItem.button else { return }
        button.addSubview(statusStack)
        NSLayoutConstraint.activate([
            statusStack.centerYAnchor.constraint(equalTo: button.centerYAnchor),
            statusStack.leadingAnchor.constraint(equalTo: button.leadingAnchor, constant: 6),
            statusStack.trailingAnchor.constraint(
                lessThanOrEqualTo: button.trailingAnchor,
                constant: -6
            )
        ])
    }

    private func configure(_ label: StatusMetricTextField, font: NSFont, width: CGFloat) {
        label.font = font
        label.textColor = .labelColor
        label.alignment = .left
        label.lineBreakMode = .byClipping
        label.isEditable = false
        label.isSelectable = false
        label.isBordered = false
        label.drawsBackground = false
        label.translatesAutoresizingMaskIntoConstraints = false
        label.widthAnchor.constraint(equalToConstant: width).isActive = true
    }

    private func configurePopover() {
        popover.behavior = .transient
        popover.animates = true
        let hostingController = NSHostingController(rootView: PopoverView(monitor: monitor))
        hostingController.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hostingController
    }

    private func updateStatusItem(with metrics: SystemMetrics) {
        guard let button = statusItem.button else { return }
        let cpu = metrics.cpu.map { ByteFormatting.percentage($0.total) } ?? "--"
        let memory = metrics.memory.map { ByteFormatting.percentage($0.usage) } ?? "--"
        let disk = metrics.disk.map { ByteFormatting.percentage($0.usage) } ?? "--"
        let download = ByteFormatting.statusRate(
            metrics.network?.downloadBytesPerSecond ?? 0
        )
        let upload = ByteFormatting.statusRate(
            metrics.network?.uploadBytesPerSecond ?? 0
        )

        cpuMetric.value = cpu
        memoryMetric.value = memory
        diskMetric.value = disk
        uploadLabel.stringValue = "↑ \(upload)"
        downloadLabel.stringValue = "↓ \(download)"
        button.toolTip = "CPU \(cpu)  内存 \(memory)  磁盘 \(disk)  下载 \(download)  上传 \(upload)"
        button.setAccessibilityValue(
            "CPU \(cpu)，内存 \(memory)，磁盘 \(disk)，下载 \(download)，上传 \(upload)"
        )
    }

    private func preferredEdge(for button: NSStatusBarButton) -> NSRectEdge {
        button.isFlipped ? .maxY : .minY
    }

    private func popoverAnchorRect(in button: NSStatusBarButton) -> NSRect {
        let iconRect = button.cell?.imageRect(forBounds: button.bounds) ?? .zero
        let rawAnchorX = iconRect.isEmpty ? button.bounds.midX : iconRect.midX
        let anchorX = min(max(rawAnchorX - 0.5, button.bounds.minX), button.bounds.maxX - 1)
        let visualBottomY = button.isFlipped
            ? button.bounds.maxY - 1
            : button.bounds.minY

        return NSRect(x: anchorX, y: visualBottomY, width: 1, height: 1)
    }

}

private final class StatusMetricTextField: NSTextField {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

private final class StatusStackView: NSStackView {
    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}

private final class StatusMetricView: NSView {
    private let valueLabel = StatusMetricTextField(labelWithString: "")
    private let iconView = NSImageView()

    var value: String {
        get { valueLabel.stringValue }
        set { valueLabel.stringValue = newValue }
    }

    init(symbolName: String, accessibilityLabel: String, font: NSFont) {
        super.init(frame: .zero)

        let symbolConfiguration = NSImage.SymbolConfiguration(
            pointSize: 11,
            weight: .medium
        )
        let image = NSImage(
            systemSymbolName: symbolName,
            accessibilityDescription: accessibilityLabel
        )?.withSymbolConfiguration(symbolConfiguration)
        image?.isTemplate = true

        iconView.image = image
        iconView.contentTintColor = .labelColor
        iconView.imageScaling = .scaleProportionallyDown
        iconView.translatesAutoresizingMaskIntoConstraints = false

        valueLabel.font = font
        valueLabel.textColor = .labelColor
        valueLabel.alignment = .left
        valueLabel.lineBreakMode = .byClipping
        valueLabel.isEditable = false
        valueLabel.isSelectable = false
        valueLabel.isBordered = false
        valueLabel.drawsBackground = false
        valueLabel.translatesAutoresizingMaskIntoConstraints = false

        let stack = StatusStackView(views: [iconView, valueLabel])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.distribution = .fill
        stack.spacing = 3
        stack.translatesAutoresizingMaskIntoConstraints = false

        addSubview(stack)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 54),
            heightAnchor.constraint(equalToConstant: 22),
            iconView.widthAnchor.constraint(equalToConstant: 13),
            iconView.heightAnchor.constraint(equalToConstant: 13),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        nil
    }
}
