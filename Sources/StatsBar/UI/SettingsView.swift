import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var monitor: SystemMonitor
    @ObservedObject var tokenUsage: TokenUsageStore
    let mouse: MouseController
    @ObservedObject var navigation: SettingsNavigationState
    @State private var isAddingWebItem = false
    @State private var webItemName = ""
    @State private var webItemURL = ""
    @State private var isRecordingHotkey = false
    @State private var hotkeyMonitor: Any?
    @State private var hotkeyError: String?

    var body: some View {
        NavigationSplitView {
            SettingsSidebarView(selection: $navigation.selection)
            .navigationSplitViewColumnWidth(min: 150, ideal: 170, max: 200)
        } detail: {
            ScrollView {
                content
                    .padding(.horizontal, 22)
                    .padding(.top, 12)
                    .padding(.bottom, 22)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(minWidth: 920, minHeight: 520)
    }

    @ViewBuilder
    private var content: some View {
        switch navigation.selection ?? .dashboard {
        case .dashboard:
            DashboardView(
                monitor: monitor,
                settingsStore: store,
                tokenUsage: tokenUsage
            )
        case .hardwareMonitor:
            hardwareMonitorSettings
        case .general:
            GeneralSettingsView()
        case .radial:
            radialLauncherSettings
        case .screenshot:
            ScreenshotSettingsView(store: store)
        case .tokens:
            TokenUsageSettingsView(store: store, tokenUsage: tokenUsage)
        case .mouse:
            MouseSettingsView(store: store, controller: mouse)
        case .cpu:
            cpuSettings
        case .memory:
            memorySettings
        case .disk:
            diskSettings
        case .network:
            networkSettings
        }
    }

    private var radialLauncherSettings: some View {
        VStack(alignment: .leading, spacing: 18) {
            settingsTitle("径向菜单", subtitle: "按住自定义快捷键在鼠标处弹出圆环启动器")
            GroupBox("开关") {
                HStack {
                    Text("启用径向菜单")
                    Spacer()
                    Toggle(
                        "",
                        isOn: binding(\.radialLauncher.enabled)
                    )
                    .labelsHidden()
                    .toggleStyle(.switch)
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            GroupBox("启动快捷键") {
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("全局快捷键")
                        Spacer()
                        Button {
                            if isRecordingHotkey {
                                stopHotkeyRecording()
                            } else {
                                startHotkeyRecording()
                            }
                        } label: {
                            Text(
                                isRecordingHotkey
                                    ? "请按下快捷键…（Esc 取消）"
                                    : store.settings.radialLauncher.hotkey.displayString
                            )
                            .frame(minWidth: 120)
                        }
                    }

                    if let hotkeyError {
                        Text(hotkeyError)
                            .font(.system(size: 11))
                            .foregroundStyle(.red)
                    } else if let warning = store.settings.radialLauncher.hotkey.conflictWarning {
                        Text(warning)
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                    } else if isRecordingHotkey {
                        Text("需包含 ⌘ 或 ⌃；按 Esc 取消")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            RadialRingEditorView(
                store: store,
                onRequestAddApplication: addApplication,
                onRequestAddWeb: {
                    webItemName = ""
                    webItemURL = ""
                    isAddingWebItem = true
                }
            )
        }
        .sheet(isPresented: $isAddingWebItem) {
            webItemSheet
        }
        .onDisappear {
            stopHotkeyRecording()
        }
    }

    private func startHotkeyRecording() {
        guard hotkeyMonitor == nil else { return }
        hotkeyError = nil
        isRecordingHotkey = true
        store.isRecordingHotkey = true
        hotkeyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            handleHotkeyRecording(event)
            return nil
        }
    }

    private func stopHotkeyRecording() {
        if let hotkeyMonitor {
            NSEvent.removeMonitor(hotkeyMonitor)
        }
        hotkeyMonitor = nil
        isRecordingHotkey = false
        store.isRecordingHotkey = false
    }

    private func handleHotkeyRecording(_ event: NSEvent) {
        if HotkeyConfig.isCancelKey(event.keyCode) {
            hotkeyError = nil
            stopHotkeyRecording()
            return
        }

        let config = HotkeyConfig.from(event: event)
        if let message = config.rejectionMessage {
            hotkeyError = message
            return
        }

        if let message = store.setRadialHotkey(config) {
            hotkeyError = message
            return
        }
        hotkeyError = nil
        stopHotkeyRecording()
    }

    private var webItemSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("添加网页")
                .font(.system(size: 15, weight: .semibold))

            TextField("名称", text: $webItemName)
                .textFieldStyle(.roundedBorder)
            TextField("网址（例如 example.com）", text: $webItemURL)
                .textFieldStyle(.roundedBorder)

            if !webItemURL.isEmpty && normalizedWebURL == nil {
                Text("请输入有效的网址")
                    .font(.system(size: 11))
                    .foregroundStyle(.red)
            }

            HStack {
                Spacer()
                Button("取消") {
                    isAddingWebItem = false
                }
                Button("添加") {
                    addWebItem()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(normalizedWebURL == nil || trimmedWebItemName.isEmpty)
            }
        }
        .padding(20)
        .frame(width: 340)
    }

    private var trimmedWebItemName: String {
        webItemName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var normalizedWebURL: URL? {
        Self.normalizedWebURL(from: webItemURL)
    }

    private static func normalizedWebURL(from input: String) -> URL? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let candidate = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let url = URL(string: candidate),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host,
              !host.isEmpty else {
            return nil
        }
        return url
    }

    private func addWebItem() {
        guard let url = normalizedWebURL else { return }
        let item = PinnedLaunchItem(
            name: trimmedWebItemName,
            kind: .web(url: url)
        )
        appendRadialItem(item)
        isAddingWebItem = false
    }

    private func addApplication() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications", isDirectory: true)
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.application]
        panel.prompt = "添加"
        panel.message = "选择一个应用"

        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard let item = Self.makeApplicationItem(from: url) else { return }
        appendRadialItem(item)
    }

    private func appendRadialItem(_ item: PinnedLaunchItem) {
        store.update { settings in
            guard settings.radialLauncher.pinnedItems.count
                < RadialLauncherSettings.maxItemCount else { return }
            settings.radialLauncher.pinnedItems.append(item)
        }
    }

    private static func makeApplicationItem(from url: URL) -> PinnedLaunchItem? {
        var bookmark = try? url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        if bookmark == nil {
            bookmark = try? url.bookmarkData(
                options: [],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
        }
        guard let data = bookmark else { return nil }
        let name = url.deletingPathExtension().lastPathComponent
        return PinnedLaunchItem(name: name, kind: .app(bookmark: data))
    }

    private var hardwareMonitorSettings: some View {
        VStack(alignment: .leading, spacing: 18) {
            settingsTitle("硬件监控设置", subtitle: "选择状态栏项目并调整布局")
            GroupBox("显示项目") {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(MonitorMetric.allCases) { metric in
                        HStack(spacing: 8) {
                            Label(metric.title, systemImage: metric.symbolName)
                            Spacer(minLength: 8)
                            Toggle(
                                "",
                                isOn: Binding(
                                    get: { store.settings.enabledMetrics.contains(metric) },
                                    set: { store.setMetric(metric, enabled: $0) }
                                )
                            )
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .disabled(isLastEnabledMetric(metric))
                        }
                        .padding(.vertical, 2)
                    }
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            GroupBox("图标间距") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("额外间距")
                        Spacer()
                        Text("\(Int(store.settings.iconSpacing)) pt")
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Slider(
                        value: binding(\.iconSpacing),
                        in: 0...24,
                        step: 1
                    )
                }
                .padding(6)
            }

            GroupBox("历史曲线") {
                HStack {
                    Text("历史曲线时间范围")
                    Spacer()
                    Picker(
                        "历史曲线时间范围",
                        selection: binding(\.historyTimeRange)
                    ) {
                        ForEach(HistoryTimeRange.allCases) { range in
                            Text(range.title).tag(range)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                }
                .padding(6)
            }

            HStack {
                Spacer()
                Button("恢复默认值") {
                    for item in store.settings.radialLauncher.pinnedItems {
                        LauncherIconStore.removeCustomIcon(for: item.id)
                    }
                    store.reset()
                }
            }
        }
    }

    private var cpuSettings: some View {
        metricDetailSettings(
            title: "CPU和GPU",
            subtitle: "配置点击 CPU 图标后显示的卡片与顺序",
            metric: .cpu,
            cards: \.cpu.cards
        )
    }

    private var memorySettings: some View {
        metricDetailSettings(
            title: "内存",
            subtitle: "配置点击内存图标后显示的卡片与顺序",
            metric: .memory,
            cards: \.memory.cards
        )
    }

    private var diskSettings: some View {
        metricDetailSettings(
            title: "硬盘",
            subtitle: "配置点击硬盘图标后显示的卡片与顺序",
            metric: .disk,
            cards: \.disk.cards
        )
    }

    private var networkSettings: some View {
        metricDetailSettings(
            title: "网络",
            subtitle: "配置点击网络图标后显示的卡片与顺序",
            metric: .network,
            cards: \.network.cards
        )
    }

    /// Card visibility on the left, live popup preview on the right. Both
    /// sides read the same `CardPreferences`; ordering is driven by dragging
    /// cards inside the preview.
    private func metricDetailSettings<Card: DetailCard>(
        title: String,
        subtitle: String,
        metric: MonitorMetric,
        cards keyPath: WritableKeyPath<AppSettings, CardPreferences<Card>>
    ) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            settingsTitle(title, subtitle: subtitle)
            HStack(alignment: .top, spacing: 20) {
                GroupBox("详情卡片") {
                    detailCardList(
                        cards: store.settings[keyPath: keyPath],
                        setVisible: { card, visible in
                            store.updateCards(keyPath) {
                                $0.setVisible(visible, for: card)
                            }
                        }
                    )
                }
                .frame(minWidth: 190, idealWidth: 210, maxWidth: 240)

                GroupBox("弹窗预览") {
                    ScrollView(.vertical) {
                        DetailCardPreviewPane(
                            visibleCards: store.settings[keyPath: keyPath].visibleCards,
                            onCommitOrder: { visibleOrder in
                                store.updateCards(keyPath) {
                                    $0.applyVisibleOrder(visibleOrder)
                                }
                            }
                        ) { card in
                            MetricDetailCardContent(
                                monitor: monitor,
                                settingsStore: store,
                                metric: metric,
                                cardID: card.id,
                                showsLiveCards: true
                            )
                        }
                    }
                    .frame(height: 560)
                }
            }
        }
    }

    private func detailCardList<Card: DetailCard>(
        cards: CardPreferences<Card>,
        setVisible: @escaping (Card, Bool) -> Void
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(cards.entries.enumerated()), id: \.element.id) { _, entry in
                if let card = Card(rawValue: entry.id) {
                    detailCardRow(
                        card: card,
                        isVisible: entry.visible,
                        canHide: !(entry.visible && cards.visibleCount <= 1),
                        setVisible: setVisible
                    )
                }
            }
            Text("预览区内按住卡片上下拖动可调整顺序")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .padding(.top, 2)
        }
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func detailCardRow<Card: DetailCard>(
        card: Card,
        isVisible: Bool,
        canHide: Bool,
        setVisible: @escaping (Card, Bool) -> Void
    ) -> some View {
        HStack(spacing: 8) {
            Text(card.title)
            Spacer(minLength: 8)
            Toggle(
                "",
                isOn: Binding(
                    get: { isVisible },
                    set: { setVisible(card, $0) }
                )
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .disabled(!canHide)
            .help(canHide ? "显示或隐藏卡片" : "每个弹窗至少保留一张卡片")
        }
        .padding(.vertical, 2)
    }

    private func settingsTitle(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 22, weight: .semibold))
            Text(subtitle)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }

    private func isLastEnabledMetric(_ metric: MonitorMetric) -> Bool {
        store.settings.enabledMetrics == [metric]
    }

    private func binding<Value>(
        _ keyPath: WritableKeyPath<AppSettings, Value>
    ) -> Binding<Value> {
        Binding(
            get: { store.settings[keyPath: keyPath] },
            set: { newValue in
                store.update { settings in
                    settings[keyPath: keyPath] = newValue
                }
            }
        )
    }
}

/// Sidebar of the settings window: the dashboard stands alone; the hardware
/// pages (monitor controls first), the launcher and the app-level general
/// page live in their own groups.
struct SettingsSidebarView: View {
    @Binding var selection: SettingsSection?

    var body: some View {
        List(selection: $selection) {
            sidebarRow(.dashboard)
            Section("硬件") {
                ForEach(SettingsSection.hardwareSections) { section in
                    sidebarRow(section)
                }
            }
            Section("功能") {
                ForEach(SettingsSection.featureSections) { section in
                    sidebarRow(section)
                }
            }
            Section("其他") {
                ForEach(SettingsSection.otherSections) { section in
                    sidebarRow(section)
                }
            }
        }
        .listStyle(.sidebar)
    }

    private func sidebarRow(_ section: SettingsSection) -> some View {
        Label(section.title, systemImage: section.symbolName)
            .tag(section)
    }
}

@MainActor
final class SettingsNavigationState: ObservableObject {
    @Published var selection: SettingsSection? = .dashboard
}

enum SettingsSection: String, Identifiable {
    case dashboard
    case hardwareMonitor
    case radial
    case screenshot
    case tokens
    case mouse
    case cpu
    case memory
    case disk
    case network
    case general

    var id: String { rawValue }

    static let hardwareSections: [SettingsSection] = [
        .hardwareMonitor,
        .cpu,
        .memory,
        .disk,
        .network
    ]
    static let featureSections: [SettingsSection] = [.radial, .screenshot, .tokens, .mouse]
    static let otherSections: [SettingsSection] = [.general]

    var title: String {
        switch self {
        case .dashboard:
            return "仪表盘"
        case .hardwareMonitor:
            return "硬件监控设置"
        case .radial:
            return "径向菜单"
        case .screenshot:
            return "截图"
        case .tokens:
            return "Tokens 用量"
        case .mouse:
            return "鼠标"
        case .cpu:
            return "CPU和GPU"
        case .memory:
            return "内存"
        case .disk:
            return "硬盘"
        case .network:
            return "网络"
        case .general:
            return "通用"
        }
    }

    var symbolName: String {
        switch self {
        case .dashboard:
            return "square.grid.2x2"
        case .hardwareMonitor:
            return "slider.horizontal.3"
        case .general:
            return "gearshape"
        case .radial:
            return "circle.hexagongrid"
        case .screenshot:
            return "viewfinder"
        case .tokens:
            return "chart.bar.xaxis"
        case .mouse:
            return "computermouse"
        case .cpu:
            return "cpu"
        case .memory:
            return "memorychip"
        case .disk:
            return "internaldrive"
        case .network:
            return "network"
        }
    }
}
