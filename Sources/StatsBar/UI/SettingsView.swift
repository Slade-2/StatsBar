import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct SettingsView: View {
    @ObservedObject var store: SettingsStore
    @State private var selection: SettingsSection? = .general
    @State private var isAddingWebItem = false
    @State private var webItemName = ""
    @State private var webItemURL = ""
    @State private var isRecordingHotkey = false
    @State private var hotkeyMonitor: Any?
    @State private var hotkeyError: String?

    var body: some View {
        NavigationSplitView {
            List(SettingsSection.allCases, selection: $selection) { section in
                Label(section.title, systemImage: section.symbolName)
                    .tag(section)
            }
            .listStyle(.sidebar)
            .navigationSplitViewColumnWidth(min: 150, ideal: 170, max: 200)
        } detail: {
            ScrollView {
                content
                    .padding(22)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(minWidth: 640, minHeight: 480)
    }

    @ViewBuilder
    private var content: some View {
        switch selection ?? .general {
        case .general:
            generalSettings
        case .radial:
            radialLauncherSettings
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
                Toggle(
                    "启用径向菜单",
                    isOn: binding(\.radialLauncher.enabled)
                )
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

            GroupBox("固定条目") {
                VStack(alignment: .leading, spacing: 10) {
                    let items = store.settings.radialLauncher.pinnedItems
                    if items.isEmpty {
                        Text("尚未添加条目")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(items) { item in
                            radialItemRow(item)
                        }
                    }

                    HStack(spacing: 8) {
                        Button {
                            addApplication()
                        } label: {
                            Label("添加应用", systemImage: "plus.app")
                        }
                        .disabled(items.count >= RadialLauncherSettings.maxItemCount)

                        Button {
                            webItemName = ""
                            webItemURL = ""
                            isAddingWebItem = true
                        } label: {
                            Label("添加网页", systemImage: "globe")
                        }
                        .disabled(items.count >= RadialLauncherSettings.maxItemCount)

                        Spacer()

                        Text("\(items.count)/\(RadialLauncherSettings.maxItemCount)")
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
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

        store.update { settings in
            settings.radialLauncher.hotkey = config
        }
        hotkeyError = nil
        stopHotkeyRecording()
    }

    private func radialItemRow(_ item: PinnedLaunchItem) -> some View {
        HStack(spacing: 10) {
            Image(nsImage: radialItemIcon(item))
                .resizable()
                .frame(width: 22, height: 22)

            TextField("名称", text: radialItemNameBinding(item))
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 220)

            Text(radialItemSubtitle(item))
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer()

            Button {
                removeRadialItem(item)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.borderless)
            .help("删除")
        }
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
        let trimmed = webItemURL.trimmingCharacters(in: .whitespacesAndNewlines)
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
        appendRadialItem(
            PinnedLaunchItem(name: trimmedWebItemName, kind: .web(url: url))
        )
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

    private func removeRadialItem(_ item: PinnedLaunchItem) {
        store.update { settings in
            settings.radialLauncher.pinnedItems.removeAll { $0.id == item.id }
        }
    }

    private func radialItemNameBinding(_ item: PinnedLaunchItem) -> Binding<String> {
        Binding(
            get: {
                store.settings.radialLauncher.pinnedItems
                    .first { $0.id == item.id }?.name ?? ""
            },
            set: { newValue in
                store.update { settings in
                    guard let index = settings.radialLauncher.pinnedItems
                        .firstIndex(where: { $0.id == item.id }) else { return }
                    settings.radialLauncher.pinnedItems[index].name = newValue
                }
            }
        )
    }

    private func radialItemSubtitle(_ item: PinnedLaunchItem) -> String {
        switch item.kind {
        case .app(let bookmark):
            return RadialLauncherStore.resolveApplicationURL(from: bookmark)?.path ?? "找不到应用"
        case .web(let url):
            return url.absoluteString
        }
    }

    private func radialItemIcon(_ item: PinnedLaunchItem) -> NSImage {
        switch item.kind {
        case .app(let bookmark):
            if let url = RadialLauncherStore.resolveApplicationURL(from: bookmark) {
                return NSWorkspace.shared.icon(forFile: url.path)
            }
            return NSImage(systemSymbolName: "questionmark.circle", accessibilityDescription: nil)
                ?? NSImage(size: NSSize(width: 22, height: 22))
        case .web:
            return NSImage(systemSymbolName: "globe", accessibilityDescription: nil)
                ?? NSImage(size: NSSize(width: 22, height: 22))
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

    private var generalSettings: some View {
        VStack(alignment: .leading, spacing: 18) {
            settingsTitle("通用", subtitle: "选择状态栏项目并调整布局")
            GroupBox("显示项目") {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(MonitorMetric.allCases) { metric in
                        Toggle(
                            isOn: Binding(
                                get: { store.settings.enabledMetrics.contains(metric) },
                                set: { store.setMetric(metric, enabled: $0) }
                            )
                        ) {
                            Label(metric.title, systemImage: metric.symbolName)
                        }
                        .disabled(isLastEnabledMetric(metric))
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
                    store.reset()
                }
            }
        }
    }

    private var cpuSettings: some View {
        VStack(alignment: .leading, spacing: 18) {
            settingsTitle("CPU", subtitle: "配置点击 CPU 图标后显示的区块")
            GroupBox("详情区块") {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("总览与历史曲线", isOn: binding(\.cpu.showOverview))
                    Toggle("逐核心使用率", isOn: binding(\.cpu.showCores))
                    Toggle("Top10 CPU 进程", isOn: binding(\.cpu.showTopProcesses))
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var memorySettings: some View {
        VStack(alignment: .leading, spacing: 18) {
            settingsTitle("内存", subtitle: "配置点击内存图标后显示的区块")
            GroupBox("详情区块") {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("总览与历史曲线", isOn: binding(\.memory.showOverview))
                    Toggle("活跃、联动、压缩、空闲分类", isOn: binding(\.memory.showBreakdown))
                    Toggle("Top10 内存进程", isOn: binding(\.memory.showTopProcesses))
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var diskSettings: some View {
        VStack(alignment: .leading, spacing: 18) {
            settingsTitle("硬盘", subtitle: "配置点击硬盘图标后显示的区块")
            GroupBox("详情区块") {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("总览与历史曲线", isOn: binding(\.disk.showOverview))
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var networkSettings: some View {
        VStack(alignment: .leading, spacing: 18) {
            settingsTitle("网络", subtitle: "配置点击网络图标后显示的区块")
            GroupBox("详情区块") {
                VStack(alignment: .leading, spacing: 10) {
                    Toggle("总览与历史曲线", isOn: binding(\.network.showOverview))
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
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

private enum SettingsSection: String, CaseIterable, Identifiable {
    case general
    case radial
    case cpu
    case memory
    case disk
    case network

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general:
            return "通用"
        case .radial:
            return "径向菜单"
        case .cpu:
            return "CPU"
        case .memory:
            return "内存"
        case .disk:
            return "硬盘"
        case .network:
            return "网络"
        }
    }

    var symbolName: String {
        switch self {
        case .general:
            return "gearshape"
        case .radial:
            return "circle.hexagongrid"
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
