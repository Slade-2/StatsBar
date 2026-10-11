import AppKit
import Combine
import SwiftUI

@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    private let monitor: SystemMonitor
    private let settingsStore: SettingsStore
    private let tokenUsage: TokenUsageStore
    private let openSettings: () -> Void
    private let openTokenUsageSettings: () -> Void
    private let popoverState = PopoverState()

    private var statusItems: [MonitorMetric: NSStatusItem] = [:]
    private var tokensStatusItem: NSStatusItem?
    private var popovers: [MonitorMetric: NSPopover] = [:]
    private var tokensPopover: NSPopover?
    private var currentPopoverMetric: MonitorMetric?
    private var isTokensPopoverCurrent = false
    private var cancellables = Set<AnyCancellable>()
    private var previousLayout: StatusBarLayout?
    private var previousShowsTokensItem: Bool?
    private var statusImageKeys: [MonitorMetric: String] = [:]
    private var statusImages: [MonitorMetric: NSImage] = [:]
    private var measuredStatusWidths: [MonitorMetric: CGFloat] = [:]
    private var tokenStatusImage: NSImage?
    private var tokenStatusImageKey: String?
    private var measuredTokensStatusWidth: CGFloat?
    private var outsideClickLocalMonitor: Any?
    private var outsideClickGlobalMonitor: Any?
    private var presentations: [ObjectIdentifier: PopoverPresentation] = [:]
    private var closingPopover: NSPopover?
    private var pendingClose: DispatchWorkItem?
    private var afterClose: (() -> Void)?
    private weak var currentPopoverWindow: NSWindow?

    private static let outsideClickEvents: NSEvent.EventTypeMask = [
        .leftMouseDown,
        .rightMouseDown,
        .otherMouseDown
    ]

    init(
        monitor: SystemMonitor,
        settingsStore: SettingsStore,
        tokenUsage: TokenUsageStore,
        openSettings: @escaping () -> Void,
        openTokenUsageSettings: @escaping () -> Void
    ) {
        self.monitor = monitor
        self.settingsStore = settingsStore
        self.tokenUsage = tokenUsage
        self.openSettings = openSettings
        self.openTokenUsageSettings = openTokenUsageSettings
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

        tokenUsage.$snapshot
            .sink { [weak self] snapshot in
                self?.updateTokensStatusItem(with: Int64(snapshot.today.total.counts.total))
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(
            for: NSApplication.didResignActiveNotification
        )
        .sink { [weak self] _ in
            DispatchQueue.main.async {
                guard !NSApplication.shared.isActive else { return }
                self?.closeCurrentPopover()
            }
        }
        .store(in: &cancellables)
    }

    private func apply(_ settings: AppSettings) {
        let showsTokensItem = settings.tokenUsageEnabled && settings.showTokensStatusItem
        let layout = StatusBarLayout(
            metrics: settings.orderedEnabledMetrics,
            spacing: settings.iconSpacing
        )

        if previousLayout?.metrics != layout.metrics || previousShowsTokensItem != showsTokensItem {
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
            let extraSpacing = metric == metrics.last && tokensStatusItem == nil ? 0 : spacing
            statusItems[metric]?.length = statusContentWidth(for: metric) + CGFloat(extraSpacing)
        }
        tokensStatusItem?.length = tokensStatusLength(spacing: spacing)
    }

    private func rebuildStatusItems(using settings: AppSettings) {
        closeCurrentPopover(animated: false)
        stopDetailSampling()
        currentPopoverMetric = nil
        popoverState.visibleMetric = nil

        for item in statusItems.values {
            NSStatusBar.system.removeStatusItem(item)
        }
        if let tokensStatusItem {
            NSStatusBar.system.removeStatusItem(tokensStatusItem)
        }
        if tokensPopover?.isShown == true {
            tokensPopover?.performClose(nil)
        }
        for popover in Array(popovers.values) where popover.isShown {
            popover.performClose(nil)
        }
        removeOutsideClickMonitor()
        statusItems.removeAll()
        tokensStatusItem = nil
        popovers.removeAll()
        tokensPopover = nil
        measuredStatusWidths.removeAll()

        let metrics = settings.orderedEnabledMetrics
        let showsTokensItem = settings.tokenUsageEnabled && settings.showTokensStatusItem
        for (index, metric) in metrics.enumerated() {
            let extraSpacing = metric == metrics.last && !showsTokensItem ? 0 : settings.iconSpacing
            let statusItem = makeStatusItem(
                for: metric,
                index: index,
                extraSpacing: extraSpacing
            )
            statusItems[metric] = statusItem
        }
        if showsTokensItem {
            tokensStatusItem = makeTokensStatusItem()
            if let button = tokensStatusItem?.button {
                button.toolTip = "StatsBar Tokens 用量"
            }
        }

        previousLayout = StatusBarLayout(
            metrics: metrics,
            spacing: settings.iconSpacing
        )
        previousShowsTokensItem = showsTokensItem
        updateStatusItems(with: monitor.metrics)
        updateTokensStatusItem(with: Int64(tokenUsage.snapshot.today.total.counts.total))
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

    private func makeTokensStatusItem() -> NSStatusItem {
        let statusItem = NSStatusBar.system.statusItem(
            withLength: tokensStatusLength(spacing: settingsStore.settings.iconSpacing)
        )
        guard let button = statusItem.button else { return statusItem }
        button.target = self
        button.action = #selector(tokensStatusItemClicked(_:))
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.image = nil
        button.title = ""
        button.alignment = .center
        button.imagePosition = .imageOnly
        button.imageHugsTitle = false
        button.imageScaling = .scaleProportionallyDown
        button.font = .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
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
        popover.behavior = .applicationDefined
        popover.animates = false
        popover.delegate = self

        let rootView = MetricDetailView(
            monitor: monitor,
            popoverState: popoverState,
            settingsStore: settingsStore,
            metric: metric,
            openSettings: { [weak self] in
                self?.openSettingsFromMenu()
            },
            quit: { [weak self] in
                self?.quitFromMenu()
            }
        )
        let presentation = PopoverPresentation()
        presentations[ObjectIdentifier(popover)] = presentation
        let hostingController = NSHostingController(
            rootView: PopoverEntrance(presentation: presentation) { rootView }
        )
        hostingController.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hostingController
        return popover
    }

    private func makeTokensPopover() -> NSPopover {
        let popover = NSPopover()
        popover.behavior = .applicationDefined
        popover.animates = false
        popover.delegate = self
        let rootView = TokensStatusPopoverView(
            tokenUsage: tokenUsage,
            openTokensUsageSettings: { [weak self] in
                guard let self else { return }
                self.closeCurrentPopover(completion: self.openTokenUsageSettings)
            }
        )
        let presentation = PopoverPresentation()
        presentations[ObjectIdentifier(popover)] = presentation
        let hostingController = NSHostingController(
            rootView: PopoverEntrance(presentation: presentation) { rootView }
        )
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

    @objc private func tokensStatusItemClicked(_ sender: NSStatusBarButton) {
        if NSApplication.shared.currentEvent?.type == .rightMouseUp {
            showTokensContextMenu(relativeTo: sender)
        } else {
            toggleTokensPopover(relativeTo: sender)
        }
    }

    private func togglePopover(
        for metric: MonitorMetric,
        relativeTo button: NSStatusBarButton
    ) {
        if let popover = popovers[metric], popover.isShown {
            closeCurrentPopover(animated: closingPopover == nil)
            return
        }
        closeCurrentPopover { [weak self, weak button] in
            guard let self, let button else { return }
            self.presentPopover(for: metric, relativeTo: button)
        }
    }

    private func presentPopover(for metric: MonitorMetric, relativeTo button: NSStatusBarButton) {
        let popover = makePopover(for: metric)
        popovers[metric] = popover
        self.currentPopoverMetric = metric
        isTokensPopoverCurrent = false
        popoverState.visibleMetric = metric
        updateProcessSampling(for: metric, settings: settingsStore.settings)
        popover.show(
            relativeTo: popoverAnchorRect(in: button),
            of: button,
            preferredEdge: preferredEdge(for: button)
        )
        installOutsideClickMonitor(for: popover)
        NSApplication.shared.activate(ignoringOtherApps: true)
        popover.contentViewController?.view.window?.makeKey()
    }

    private func toggleTokensPopover(relativeTo button: NSStatusBarButton) {
        if let tokensPopover, tokensPopover.isShown {
            closeCurrentPopover(animated: closingPopover == nil)
            return
        }
        closeCurrentPopover { [weak self, weak button] in
            guard let self, let button else { return }
            self.presentTokensPopover(relativeTo: button)
        }
    }

    private func presentTokensPopover(relativeTo button: NSStatusBarButton) {
        let popover = makeTokensPopover()
        tokensPopover = popover
        currentPopoverMetric = nil
        isTokensPopoverCurrent = true
        popover.show(
            relativeTo: popoverAnchorRect(in: button),
            of: button,
            preferredEdge: preferredEdge(for: button)
        )
        installOutsideClickMonitor(for: popover)
        NSApplication.shared.activate(ignoringOtherApps: true)
        popover.contentViewController?.view.window?.makeKey()
    }

    private func installOutsideClickMonitor(for popover: NSPopover) {
        removeOutsideClickMonitor()
        currentPopoverWindow = popover.contentViewController?.view.window

        outsideClickLocalMonitor = NSEvent.addLocalMonitorForEvents(
            matching: Self.outsideClickEvents.union(.keyDown)
        ) { [weak self] event in
            if event.type == .keyDown {
                if event.keyCode == 53, event.window === self?.currentPopoverWindow {
                    self?.closeCurrentPopover()
                    return nil
                }
            } else if event.window != nil {
                self?.handleOutsideClick(event)
            }
            return event
        }
        outsideClickGlobalMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: Self.outsideClickEvents
        ) { [weak self] _ in
            self?.closeCurrentPopover()
        }
    }

    private func handleOutsideClick(_ event: NSEvent) {
        guard let currentPopoverWindow,
              event.window !== currentPopoverWindow,
              !isMenuWindow(event.window),
              !isStatusBarWindow(event.window) else {
            return
        }
        closeCurrentPopover()
    }

    private func isMenuWindow(_ window: NSWindow?) -> Bool {
        guard let window else { return false }
        if window.level == .popUpMenu {
            return true
        }
        return NSStringFromClass(type(of: window))
            .localizedCaseInsensitiveContains("Menu")
    }

    private var currentPopover: NSPopover? {
        if isTokensPopoverCurrent { return tokensPopover }
        return currentPopoverMetric.flatMap { popovers[$0] }
    }

    /// All dismissal routes share one content animation. Explicit toggles or
    /// actions can finish an in-flight close and replace its pending action.
    private func closeCurrentPopover(animated: Bool = true, completion: (() -> Void)? = nil) {
        if closingPopover != nil {
            // Duplicate outside-click / resign-active notifications must not
            // shorten the animation. Explicit toggles/actions can finish it.
            if !animated || completion != nil {
                afterClose = completion
                finishClosingPopover()
            }
            return
        }
        guard let popover = currentPopover, popover.isShown else {
            removeOutsideClickMonitor()
            completion?()
            return
        }
        closingPopover = popover
        afterClose = completion
        popover.animates = false
        guard animated,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let presentation = presentations[ObjectIdentifier(popover)] else {
            finishClosingPopover()
            return
        }
        presentation.beginClosing()
        let work = DispatchWorkItem { [weak self, weak popover] in
            guard let self, let popover, self.closingPopover === popover else { return }
            self.finishClosingPopover()
        }
        pendingClose = work
        DispatchQueue.main.asyncAfter(deadline: .now() + PopoverPresentation.closeDuration, execute: work)
    }

    private func finishClosingPopover() {
        pendingClose?.cancel()
        pendingClose = nil
        guard let popover = closingPopover else { return }
        let completion = afterClose
        afterClose = nil
        closingPopover = nil
        popover.close()
        completion?()
    }

    // Covers AppKit's cancelOperation / accessibility Cancel routes as well.
    func popoverShouldClose(_ popover: NSPopover) -> Bool {
        closeCurrentPopover()
        return false
    }

    private func removeOutsideClickMonitor() {
        if let outsideClickLocalMonitor {
            NSEvent.removeMonitor(outsideClickLocalMonitor)
            self.outsideClickLocalMonitor = nil
        }
        if let outsideClickGlobalMonitor {
            NSEvent.removeMonitor(outsideClickGlobalMonitor)
            self.outsideClickGlobalMonitor = nil
        }
        currentPopoverWindow = nil
    }

    private func isStatusBarWindow(_ window: NSWindow?) -> Bool {
        guard let window else { return false }
        return statusItems.values.contains {
            $0.button?.window === window
        } || tokensStatusItem?.button?.window === window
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

    private func showTokensContextMenu(relativeTo button: NSStatusBarButton) {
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
        button.toolTip = "StatsBar Tokens 用量"
        if let event = NSApplication.shared.currentEvent {
            NSMenu.popUpContextMenu(menu, with: event, for: button)
        }
    }

    @objc private func openSettingsFromMenu() {
        closeCurrentPopover(completion: openSettings)
    }

    @objc private func quitFromMenu() {
        closeCurrentPopover { NSApplication.shared.terminate(nil) }
    }

    private func updateStatusItems(with metrics: SystemMetrics) {
        for (metric, statusItem) in statusItems {
            guard let button = statusItem.button else { continue }

            let image: NSImage
            switch metric {
            case .cpu:
                let cpuValue = metrics.cpu.map {
                    ByteFormatting.percentage($0.total)
                } ?? "--"
                let gpuValue = metrics.gpu?.usage.map {
                    ByteFormatting.percentage($0)
                } ?? "--"
                image = cpuStatusImage(cpu: cpuValue, gpu: gpuValue)
                updateAccessibility(
                    for: button,
                    metric: metric,
                    value: "CPU \(cpuValue) / GPU \(gpuValue)",
                    toolTip: "CPU \(cpuValue) / GPU \(gpuValue)"
                )
            case .memory:
                let value = metrics.memory.map {
                    ByteFormatting.percentage($0.pressure)
                } ?? "--"
                image = metricStatusImage(metric: metric, value: value)
                updateAccessibility(for: button, metric: metric, value: "内存 \(value)")
            case .disk:
                let value = metrics.disk.map {
                    ByteFormatting.percentage($0.usage)
                } ?? "--"
                image = metricStatusImage(metric: metric, value: value)
                updateAccessibility(for: button, metric: metric, value: "硬盘 \(value)")
            case .network:
                let download = ByteFormatting.compactStatusRate(
                    metrics.network?.downloadBytesPerSecond ?? 0
                )
                let upload = ByteFormatting.compactStatusRate(
                    metrics.network?.uploadBytesPerSecond ?? 0
                )
                image = networkStatusImage(download: download, upload: upload)
                updateAccessibility(
                    for: button,
                    metric: metric,
                    value: "下载 \(ByteFormatting.statusRate(metrics.network?.downloadBytesPerSecond ?? 0))，上传 \(ByteFormatting.statusRate(metrics.network?.uploadBytesPerSecond ?? 0))"
                )
            }

            button.image = image
            measuredStatusWidths[metric] = image.size.width
            let length = image.size.width + statusItemExtraSpacing(for: metric)
            if abs(statusItem.length - length) > 0.5 {
                statusItem.length = length
            }
        }
    }

    private func updateTokensStatusItem(with total: Int64) {
        guard let statusItem = tokensStatusItem,
              let button = statusItem.button else { return }
        let value = TokenFormatting.compactStatusTokens(total)
        let key = value
        if tokenStatusImageKey != key || tokenStatusImage == nil {
            let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: NSColor.black
            ]
            let text = "Σ \(value)" as NSString
            let textSize = text.size(withAttributes: attributes)
            let size = NSSize(width: ceil(textSize.width), height: 16)
            tokenStatusImage = templateImage(size: size) { _ in
                text.draw(
                    at: NSPoint(x: 0, y: (size.height - textSize.height) / 2),
                    withAttributes: attributes
                )
                return true
            }
            tokenStatusImageKey = key
            measuredTokensStatusWidth = size.width
        }
        guard let image = tokenStatusImage else { return }
        button.image = image
        let length = tokensStatusLength(spacing: settingsStore.settings.iconSpacing)
        if abs(statusItem.length - length) > 0.5 {
            statusItem.length = length
        }
        button.toolTip = "Tokens 今日 \(TokenFormatting.tokens(total))"
        button.setAccessibilityLabel("Tokens")
        button.setAccessibilityValue(TokenFormatting.tokens(total))
    }

    private func tokensStatusLength(spacing: Double) -> CGFloat {
        tokensStatusContentWidth() + CGFloat(spacing)
    }

    private func tokensStatusContentWidth() -> CGFloat {
        if let measuredTokensStatusWidth { return measuredTokensStatusWidth }
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        return ceil(("Σ 1.2B" as NSString).size(withAttributes: [.font: font]).width)
    }

    /// Extra gap appended to an item so neighbours keep the configured spacing.
    private func statusItemExtraSpacing(for metric: MonitorMetric) -> CGFloat {
        let layout = previousLayout ?? StatusBarLayout(
            metrics: settingsStore.settings.orderedEnabledMetrics,
            spacing: settingsStore.settings.iconSpacing
        )
        return layout.metrics.last == metric && previousShowsTokensItem != true
            ? 0
            : CGFloat(layout.spacing)
    }

    private func metricStatusImage(metric: MonitorMetric, value: String) -> NSImage {
        cachedStatusImage(for: metric, key: value) {
            let font = statusFont(for: metric)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: NSColor.black
            ]
            let text = paddedStatusPercentage(value) as NSString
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

    private func cpuStatusImage(cpu: String, gpu: String) -> NSImage {
        cachedStatusImage(for: .cpu, key: "\(cpu)|\(gpu)") {
            let font = statusFont(for: .cpu)
            // Include the complete font line box and 1pt above/below each row.
            let lineHeight = ceil(font.ascender - font.descender + font.leading) + 2
            return twoLineStatusImage(
                top: paddedStatusPercentage(cpu),
                bottom: paddedStatusPercentage(gpu),
                font: font,
                lineHeight: lineHeight,
                textPadding: 1,
                symbolName: MonitorMetric.cpu.symbolName
            )
        }
    }

    private func networkStatusImage(download: String, upload: String) -> NSImage {
        cachedStatusImage(for: .network, key: "\(upload)\n\(download)") {
            twoLineStatusImage(
                top: "↑\(upload)",
                bottom: "↓\(download)",
                font: statusFont(for: .network),
                lineHeight: 10
            )
        }
    }

    /// Rasterize both rows with explicit line boxes; retain the network's compact geometry.
    private func twoLineStatusImage(
        top: String,
        bottom: String,
        font: NSFont,
        lineHeight: CGFloat,
        textPadding: CGFloat = 0,
        symbolName: String? = nil
    ) -> NSImage {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: NSColor.black
        ]
        let topText = top as NSString
        let bottomText = bottom as NSString
        let topWidth = topText.size(withAttributes: attributes).width
        let bottomWidth = bottomText.size(withAttributes: attributes).width
        let textWidth = ceil(max(topWidth, bottomWidth))
        let iconSize = NSSize(width: 13, height: 13)
        let textX: CGFloat = symbolName == nil ? 0 : iconSize.width + 3
        let imageSize = NSSize(
            width: textX + textWidth + textPadding,
            height: lineHeight * 2
        )
        let symbol = symbolName.flatMap {
            NSImage(systemSymbolName: $0, accessibilityDescription: nil)?
                .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .medium))
        }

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
            topText.draw(
                at: NSPoint(x: textX + textWidth - topWidth, y: lineHeight + textPadding),
                withAttributes: attributes
            )
            bottomText.draw(
                at: NSPoint(x: textX + textWidth - bottomWidth, y: textPadding),
                withAttributes: attributes
            )
            return true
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
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        guard let representation = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: Int(ceil(size.width * scale)),
            pixelsHigh: Int(ceil(size.height * scale)),
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            return NSImage(size: size)
        }
        representation.size = size

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(
            bitmapImageRep: representation
        )
        _ = drawingHandler(NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()

        let image = NSImage(size: size)
        image.addRepresentation(representation)
        image.isTemplate = true
        return image
    }

    private func updateAccessibility(
        for button: NSStatusBarButton,
        metric: MonitorMetric,
        value: String,
        toolTip: String? = nil
    ) {
        button.toolTip = toolTip ?? "StatsBar \(metric.title)：\(value)"
        button.setAccessibilityLabel(metric.title)
        button.setAccessibilityValue(value)
    }

    func popoverDidClose(_ notification: Notification) {
        if let popover = notification.object as? NSPopover {
            presentations[ObjectIdentifier(popover)] = nil
            if closingPopover === popover {
                pendingClose?.cancel()
                pendingClose = nil
                closingPopover = nil
                let completion = afterClose
                afterClose = nil
                DispatchQueue.main.async { completion?() }
            }
        }
        removeOutsideClickMonitor()

        if let closedPopover = notification.object as? NSPopover,
           closedPopover === tokensPopover {
            tokensPopover = nil
            isTokensPopoverCurrent = false
            closedPopover.contentViewController = nil
            return
        }

        guard let closedPopover = notification.object as? NSPopover,
              let metric = popovers.first(where: { $0.value === closedPopover })?.key,
              currentPopoverMetric == metric else {
            return
        }

        currentPopoverMetric = nil
        isTokensPopoverCurrent = false
        popoverState.visibleMetric = nil
        stopDetailSampling()
        closedPopover.contentViewController = nil
        popovers[metric] = nil
    }

    private func stopDetailSampling() {
        monitor.setProcessSamplingEnabled(false)
        monitor.setNetworkProcessSamplingEnabled(false)
    }

    private func updateProcessSampling(
        for metric: MonitorMetric?,
        settings: AppSettings
    ) {
        let needsProcesses: Bool
        switch metric {
        case .cpu:
            needsProcesses = settings.cpu.cards.isVisible(.topProcesses)
        case .memory:
            needsProcesses = settings.memory.cards.isVisible(.topProcesses)
        case .disk:
            needsProcesses = settings.disk.cards.isVisible(.topProcesses)
        case .network, nil:
            needsProcesses = false
        }
        monitor.setProcessSamplingEnabled(needsProcesses)
        monitor.setNetworkProcessSamplingEnabled(
            metric == .network && settings.network.cards.isVisible(.topProcesses)
        )
    }

    private func metric(for tag: Int) -> MonitorMetric? {
        let metrics = settingsStore.settings.orderedEnabledMetrics
        guard metrics.indices.contains(tag) else { return nil }
        return metrics[tag]
    }

    private func statusContentWidth(for metric: MonitorMetric) -> CGFloat {
        measuredStatusWidths[metric] ?? maximumStatusContentWidth(for: metric)
    }

    /// Widest content an item can show, used until the first sample arrives.
    private func maximumStatusContentWidth(for metric: MonitorMetric) -> CGFloat {
        let font = statusFont(for: metric)
        let text: String
        switch metric {
        case .cpu:
            text = "100%"
        case .memory, .disk:
            text = "100%"
        case .network:
            text = "↑1023K"
        }
        return 13 + 3 + ceil(
            (text as NSString).size(withAttributes: [.font: font]).width
        ) + (metric == .cpu ? 1 : 0)
    }

    /// Leading pad that is exactly as wide as a digit, so one- and two-digit
    /// percentages share the same width.
    private static let statusPercentagePadding: String = {
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        let digitWidth = ("0" as NSString).size(withAttributes: [.font: font]).width
        let figureSpaceWidth = ("\u{2007}" as NSString)
            .size(withAttributes: [.font: font]).width
        return abs(figureSpaceWidth - digitWidth) < 0.01 ? "\u{2007}" : " "
    }()

    /// Pads `9%` to `" 9%"` so the value keeps a two-digit field; `100%` and
    /// non-percentage placeholders are returned unchanged.
    private func paddedStatusPercentage(_ text: String) -> String {
        guard text.hasSuffix("%") else { return text }
        let digits = text.dropLast()
        guard digits.count < 2 else { return text }
        return Self.statusPercentagePadding + text
    }

    private func statusFont(for metric: MonitorMetric) -> NSFont {
        switch metric {
        case .network:
            return .monospacedSystemFont(ofSize: 9, weight: .medium)
        case .cpu, .memory, .disk:
            return .monospacedDigitSystemFont(ofSize: 11, weight: .medium)
        }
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
