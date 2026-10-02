import SwiftUI

struct SettingsView: View {
    @ObservedObject var store: SettingsStore
    @State private var selection: SettingsSection? = .general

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
    case cpu
    case memory
    case disk
    case network

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general:
            return "通用"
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
