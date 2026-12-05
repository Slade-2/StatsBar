import AppKit
import Combine
import ImageIO
import os
import SwiftUI

@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    private let monitor: SystemMonitor
    private let settingsStore: SettingsStore
    private let tokenUsage: TokenUsageStore
    private let openSettings: (SettingsSection?) -> Void
    private let popoverState = PopoverState()

    private var statusItems: [MonitorMetric: NSStatusItem] = [:]
    private var tokensStatusItem: NSStatusItem?
    private var popovers: [MonitorMetric: NSPopover] = [:]
    private var tokensPopover: NSPopover?
    private var currentPopoverMetric: MonitorMetric?
    private var isTokensPopoverCurrent = false
    private var isClosingPopoverExplicitly = false
    private var deactivatedPopoverClick: (windowNumber: Int, mouseDownCount: UInt32)?
    private var cancellables = Set<AnyCancellable>()
    private var previousLayout: StatusBarLayout?
    private var previousShowsTokensItem: Bool?
    private var statusImageKeys: [MonitorMetric: String] = [:]
    private var statusImages: [MonitorMetric: NSImage] = [:]
    private var measuredStatusWidths: [MonitorMetric: CGFloat] = [:]
    private var tokenStatusImage: NSImage?
    private var tokenStatusImageKey: String?
    private var measuredTokensStatusWidth: CGFloat?
    private var tokensWallpaper: WallpaperStrip?
    private var tokensBackgroundBright: Bool?
    private var wallpaperChanges: DispatchSourceFileSystemObject?
    private var outsideClickLocalMonitor: Any?
    private var outsideClickGlobalMonitor: Any?

    private static let outsideClickEvents: NSEvent.EventTypeMask = [
        .leftMouseDown, .rightMouseDown, .otherMouseDown
    ]

    init(
        monitor: SystemMonitor,
        settingsStore: SettingsStore,
        tokenUsage: TokenUsageStore,
        openSettings: @escaping (SettingsSection?) -> Void
    ) {
        self.monitor = monitor
        self.settingsStore = settingsStore
        self.tokenUsage = tokenUsage
        self.openSettings = openSettings
        super.init()

        bind()
    }

    deinit {
        wallpaperChanges?.cancel()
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
                self?.updateTokensStatusItem(using: snapshot)
            }
            .store(in: &cancellables)

        bindTokensAppearance()

        NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)
            .sink { [weak self] _ in
                self?.closeCurrentPopover()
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
        closeCurrentPopover()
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
            tokensStatusItem = makeTokensStatusItem(spacing: settings.iconSpacing)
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
        updateTokensStatusItem(using: tokenUsage.snapshot)
        refreshTokensWallpaper()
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

    private func makeTokensStatusItem(spacing: Double) -> NSStatusItem {
        let statusItem = NSStatusBar.system.statusItem(
            withLength: tokensStatusLength(spacing: spacing)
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

    private func maxPopoverHeight(for button: NSStatusBarButton) -> CGFloat {
        let visibleHeight = (button.window?.screen ?? NSScreen.main)?.visibleFrame.height ?? 900
        return floor(max(visibleHeight * 0.76, 360))
    }

    private func makePopover(
        for metric: MonitorMetric,
        maxHeight: CGFloat
    ) -> NSPopover {
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self

        let targetSection = Self.settingsSection(for: metric)
        let rootView = MetricDetailView(
            monitor: monitor,
            popoverState: popoverState,
            settingsStore: settingsStore,
            metric: metric,
            maxPopoverHeight: maxHeight,
            openSettings: { [weak self] in
                self?.openSettings(section: targetSection)
            },
            quit: { [weak self] in
                self?.quitFromMenu()
            }
        )
        let hostingController = NSHostingController(rootView: rootView)
        hostingController.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hostingController
        return popover
    }

    private func makeTokensPopover(maxHeight: CGFloat) -> NSPopover {
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = false
        popover.delegate = self
        let rootView = TokensStatusPopoverView(
            tokenUsage: tokenUsage,
            maxPopoverHeight: maxHeight,
            openTokensUsageSettings: { [weak self] in
                self?.openSettings(section: .tokens)
            },
            quit: { [weak self] in
                self?.quitFromMenu()
            }
        )
        let hostingController = NSHostingController(rootView: rootView)
        hostingController.sizingOptions = [.preferredContentSize]
        popover.contentViewController = hostingController
        return popover
    }

    private static func settingsSection(for metric: MonitorMetric) -> SettingsSection {
        switch metric {
        case .cpu: return .cpu
        case .memory: return .memory
        case .disk: return .disk
        case .network: return .network
        }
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
        guard !consumeDeactivatedPopoverClick(for: button) else { return }
        if let popover = popovers[metric], popover.isShown {
            closeCurrentPopover()
            return
        }
        closeCurrentPopover { [weak self, weak button] in
            guard let self, let button else { return }
            self.presentPopover(for: metric, relativeTo: button)
        }
    }

    private func presentPopover(for metric: MonitorMetric, relativeTo button: NSStatusBarButton) {
        let popover = makePopover(for: metric, maxHeight: maxPopoverHeight(for: button))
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
        NSApplication.shared.activate(ignoringOtherApps: true)
        if let window = popover.contentViewController?.view.window {
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            if window.level < .popUpMenu {
                window.level = .popUpMenu
            }
            window.makeKey()
        }
        installOutsideClickMonitors()
    }

    private func toggleTokensPopover(relativeTo button: NSStatusBarButton) {
        guard !consumeDeactivatedPopoverClick(for: button) else { return }
        if let tokensPopover, tokensPopover.isShown {
            closeCurrentPopover()
            return
        }
        closeCurrentPopover { [weak self, weak button] in
            guard let self, let button else { return }
            self.presentTokensPopover(relativeTo: button)
        }
    }

    private func presentTokensPopover(relativeTo button: NSStatusBarButton) {
        let popover = makeTokensPopover(maxHeight: maxPopoverHeight(for: button))
        tokensPopover = popover
        currentPopoverMetric = nil
        isTokensPopoverCurrent = true
        popover.show(
            relativeTo: popoverAnchorRect(in: button),
            of: button,
            preferredEdge: preferredEdge(for: button)
        )
        NSApplication.shared.activate(ignoringOtherApps: true)
        if let window = popover.contentViewController?.view.window {
            window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            if window.level < .popUpMenu {
                window.level = .popUpMenu
            }
            window.makeKey()
        }
        installOutsideClickMonitors()
    }

    // Transient popovers can miss outside interactions in a menu-bar app.
    // Observe mouse events without consuming them; native Esc handling stays intact.
    private func installOutsideClickMonitors() {
        removeOutsideClickMonitors()
        guard currentPopover?.isShown == true else { return }
        outsideClickLocalMonitor = NSEvent.addLocalMonitorForEvents(
            matching: Self.outsideClickEvents
        ) { [weak self] event in
            self?.handleLocalMouseDown(event)
            return event
        }
        outsideClickGlobalMonitor = NSEvent.addGlobalMonitorForEvents(
            matching: Self.outsideClickEvents
        ) { [weak self] event in
            guard let self else { return }
            // The system menu bar can deliver the anchor press to the global monitor first.
            if event.type == .leftMouseDown,
               self.currentStatusItemWindow?.frame.contains(event.locationInWindow) == true {
                return
            }
            self.closeCurrentPopover()
        }
    }

    private func handleLocalMouseDown(_ event: NSEvent) {
        guard let window = event.window,
              window !== currentPopover?.contentViewController?.view.window,
              !isStatusBarWindow(window),
              window.level != .popUpMenu,
              !NSStringFromClass(type(of: window)).localizedCaseInsensitiveContains("Menu") else {
            return
        }
        closeCurrentPopover()
    }

    private func isStatusBarWindow(_ window: NSWindow) -> Bool {
        statusItems.values.contains { $0.button?.window === window }
            || tokensStatusItem?.button?.window === window
    }

    private func removeOutsideClickMonitors() {
        if let outsideClickLocalMonitor {
            NSEvent.removeMonitor(outsideClickLocalMonitor)
            self.outsideClickLocalMonitor = nil
        }
        if let outsideClickGlobalMonitor {
            NSEvent.removeMonitor(outsideClickGlobalMonitor)
            self.outsideClickGlobalMonitor = nil
        }
    }

    private var currentPopover: NSPopover? {
        if isTokensPopoverCurrent { return tokensPopover }
        return currentPopoverMetric.flatMap { popovers[$0] }
    }

    private var currentStatusItemWindow: NSWindow? {
        if isTokensPopoverCurrent { return tokensStatusItem?.button?.window }
        return currentPopoverMetric.flatMap { statusItems[$0]?.button?.window }
    }

    private func consumeDeactivatedPopoverClick(for button: NSStatusBarButton) -> Bool {
        guard let click = deactivatedPopoverClick else { return false }
        deactivatedPopoverClick = nil
        return NSApp.currentEvent?.type == .leftMouseUp
            && button.window?.windowNumber == click.windowNumber
            && CGEventSource.counterForEventType(.hidSystemState, eventType: .leftMouseDown) == click.mouseDownCount
    }

    private func closeCurrentPopover(completion: (() -> Void)? = nil) {
        removeOutsideClickMonitors()
        if let currentPopover {
            isClosingPopoverExplicitly = true
            defer { isClosingPopoverExplicitly = false }
            currentPopover.performClose(nil)
        }
        completion?()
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

    private func openSettings(section: SettingsSection?) {
        closeCurrentPopover { [weak self] in
            self?.openSettings(section)
        }
    }

    @objc private func openSettingsFromMenu() {
        openSettings(section: nil)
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

    private static let darkTokenGold = NSColor(srgbRed: 138 / 255, green: 109 / 255, blue: 0, alpha: 1)
    private static let tokensContrastLog = Logger(subsystem: "com.example.StatsBar", category: "TokensContrast")

    private func bindTokensAppearance() {
        NSApp.publisher(for: \.effectiveAppearance, options: [.new])
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.updateTokensStatusItem(using: self.tokenUsage.snapshot)
                self.refreshTokensWallpaper()
            }
            .store(in: &cancellables)

        let workspace = NSWorkspace.shared
        workspace.notificationCenter.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
            .merge(with: NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification))
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.refreshTokensWallpaper() }
            .store(in: &cancellables)

        // Watch the directory because WallpaperAgent can replace its store atomically.
        let store = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.apple.wallpaper/Store", isDirectory: true)
        let descriptor = open(store.path, O_EVTONLY)
        if descriptor >= 0 {
            let changes = DispatchSource.makeFileSystemObjectSource(
                fileDescriptor: descriptor, eventMask: .write, queue: .main
            )
            changes.setEventHandler { [weak self] in self?.refreshTokensWallpaper() }
            changes.setCancelHandler { close(descriptor) }
            changes.resume()
            wallpaperChanges = changes
        }

        // The store layout and timing vary across macOS versions. Recheck the public URL
        // if no file event arrives or the URL has not caught up with the event yet.
        Timer.publish(every: 1, tolerance: 0.2, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.refreshTokensWallpaper() }
            .store(in: &cancellables)
    }

    private func refreshTokensWallpaper() {
        guard tokensStatusItem != nil else { return }
        let strip = NSScreen.screens.first.flatMap { screen in
            NSWorkspace.shared.desktopImageURL(for: screen).flatMap { url -> WallpaperStrip? in
                guard url.isFileURL else { return nil }
                let modified = try? url.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
                return WallpaperStrip(url: url, screenHeight: screen.frame.height, modified: modified)
            }
        }
        guard strip != tokensWallpaper else { return }
        tokensWallpaper = strip
        guard let strip else {
            tokensBackgroundBright = nil
            updateTokensStatusItem(using: tokenUsage.snapshot)
            return
        }

        DispatchQueue.global(qos: .utility).async { [weak self] in
            let luminance = strip.averageLuminance()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.tokensWallpaper == strip else { return }
                self.applyTokensWallpaperLuminance(luminance)
            }
        }
    }

    private func applyTokensWallpaperLuminance(_ luminance: Double?) {
        if let luminance {
            let goldContrast = WallpaperStrip.contrast(luminance, WallpaperStrip.goldLuminance)
            let yellowContrast = WallpaperStrip.contrast(luminance, WallpaperStrip.yellowLuminance)
            // Hold the current color only around the point where the contrasts are nearly equal.
            if tokensBackgroundBright == nil || abs(luminance - WallpaperStrip.crossover) >= 0.005 {
                tokensBackgroundBright = goldContrast >= yellowContrast
            }
            let bright = tokensBackgroundBright == true
            let color = bright ? "#8A6D00" : "#FFD60A"
            let contrast = bright ? goldContrast : yellowContrast
            Self.tokensContrastLog.info("Wallpaper strip luminance \(luminance, privacy: .public), Tokens normal color \(color, privacy: .public), estimated contrast \(contrast, privacy: .public):1")
        } else {
            tokensBackgroundBright = nil
        }
        updateTokensStatusItem(using: tokenUsage.snapshot)
    }

    private func updateTokensStatusItem(using snapshot: TokenUsageSnapshot) {
        guard let statusItem = tokensStatusItem,
              let button = statusItem.button else { return }
        let total = Int64(snapshot.today.total.counts.total)
        let value = TokenFormatting.compactStatusTokens(total)
        let isDark = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
        let backgroundBright = tokensBackgroundBright ?? !isDark
        let key = "\(value)|\(snapshot.isAlerting)|\(isDark)|\(backgroundBright)"
        if tokenStatusImageKey != key || tokenStatusImage == nil {
            let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .medium)
            let color = snapshot.isAlerting
                ? NSColor(srgbRed: 1, green: 69 / 255, blue: 58 / 255, alpha: 1)
                : (backgroundBright ? Self.darkTokenGold : NSColor(DashboardTheme.tokens))
            let attributes: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: color
            ]
            let text = "Σ \(value)" as NSString
            let textSize = text.size(withAttributes: attributes)
            let size = NSSize(width: ceil(textSize.width), height: 16)
            tokenStatusImage = statusBitmap(size: size, isTemplate: false) { _ in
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
        let length = tokensStatusLength(spacing: previousLayout?.spacing ?? settingsStore.settings.iconSpacing)
        if statusItem.length != length {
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

            return statusBitmap(size: imageSize) { _ in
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
                top: String(repeating: " ", count: max(0, 4 - cpu.count)) + cpu,
                bottom: String(repeating: " ", count: max(0, 4 - gpu.count)) + gpu,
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

        return statusBitmap(size: imageSize) { _ in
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

    private func statusBitmap(
        size: NSSize,
        isTemplate: Bool = true,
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
        image.isTemplate = isTemplate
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

    func popoverShouldClose(_ popover: NSPopover) -> Bool {
        // Keep the popover shown until its anchor's toggle action can close it.
        guard !isClosingPopoverExplicitly,
              let event = NSApp.currentEvent,
              event.type == .leftMouseDown,
              let window = event.window else { return true }
        return window !== currentStatusItemWindow
    }

    func popoverDidClose(_ notification: Notification) {
        // In a full-screen Space the anchor press can deactivate the app before the button action.
        // Match the same physical mouse press even if it has already been released.
        if let event = NSApp.currentEvent,
           event.type == .appKitDefined,
           event.subtype == .applicationDeactivated,
           let window = currentStatusItemWindow,
           window.frame.contains(NSEvent.mouseLocation) {
            let mouseDownCount = CGEventSource.counterForEventType(.hidSystemState, eventType: .leftMouseDown)
            deactivatedPopoverClick = (window.windowNumber, mouseDownCount)
        }
        removeOutsideClickMonitors()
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
        case .cpu, .network:
            return .monospacedSystemFont(ofSize: 9, weight: .medium)
        case .memory, .disk:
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

private struct WallpaperStrip: Equatable {
    let url: URL
    let screenHeight: CGFloat
    let modified: Date?

    static let goldLuminance = luminance(red: 138, green: 109, blue: 0)
    static let yellowLuminance = luminance(red: 255, green: 214, blue: 10)
    static let crossover = sqrt((goldLuminance + 0.05) * (yellowLuminance + 0.05)) - 0.05

    static func contrast(_ first: Double, _ second: Double) -> Double {
        (max(first, second) + 0.05) / (min(first, second) + 0.05)
    }

    private static func luminance(red: UInt8, green: UInt8, blue: UInt8) -> Double {
        func linear(_ byte: UInt8) -> Double {
            let component = Double(byte) / 255
            return component <= 0.04045 ? component / 12.92 : pow((component + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
    }

    func averageLuminance() -> Double? {
        guard screenHeight > 0,
              let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 768
              ] as CFDictionary),
              let sRGB = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }

        let rows = max(1, Int((CGFloat(image.height) * min(24 / screenHeight, 1)).rounded()))
        let stripBounds = CGRect(x: 0, y: 0, width: image.width, height: rows)
        guard let strip = image.cropping(to: stripBounds),
              let context = CGContext(
                  data: nil, width: strip.width, height: strip.height, bitsPerComponent: 8,
                  bytesPerRow: strip.width * 4, space: sRGB,
                  bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
              ),
              let bytes = context.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        context.draw(strip, in: stripBounds)

        var total = 0.0
        for row in 0..<strip.height {
            for column in 0..<strip.width {
                let offset = row * context.bytesPerRow + column * 4
                guard bytes[offset + 3] == 255 else { return nil }
                total += Self.luminance(red: bytes[offset], green: bytes[offset + 1], blue: bytes[offset + 2])
            }
        }
        return total / Double(strip.width * strip.height)
    }
}
