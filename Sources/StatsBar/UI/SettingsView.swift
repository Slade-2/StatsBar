import AppKit
import SwiftUI

struct SettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var store: SettingsStore
    @ObservedObject var monitor: SystemMonitor
    @ObservedObject var tokenUsage: TokenUsageStore
    let mouse: MouseController
    @ObservedObject var navigation: SettingsNavigationState

    var body: some View {
        NavigationSplitView {
            SettingsSidebarView(selection: $navigation.selection)
                .navigationSplitViewColumnWidth(min: 176, ideal: 196, max: 224)
        } detail: {
            detailContainer
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .background(detailCanvasBackground)
        }
        .frame(minWidth: 920, minHeight: 520)
    }

    @ViewBuilder
    private var detailContainer: some View {
        let current = navigation.selection ?? .dashboard
        switch current {
        // Dual-pane hardware pages own their own vertical preview ScrollView,
        // avoiding nested scrolling and filling the full window height.
        case .cpu:
            MetricDetailSettingsView(
                store: store,
                monitor: monitor,
                title: "CPU 和 GPU",
                subtitle: "配置点击 CPU 图标后显示的卡片与顺序",
                metric: .cpu,
                cardsKeyPath: \.cpu.cards
            )
        case .memory:
            MetricDetailSettingsView(
                store: store,
                monitor: monitor,
                title: "内存",
                subtitle: "配置点击内存图标后显示的卡片与顺序",
                metric: .memory,
                cardsKeyPath: \.memory.cards
            )
        case .disk:
            MetricDetailSettingsView(
                store: store,
                monitor: monitor,
                title: "硬盘",
                subtitle: "配置点击硬盘图标后显示的卡片与顺序",
                metric: .disk,
                cardsKeyPath: \.disk.cards
            )
        case .network:
            MetricDetailSettingsView(
                store: store,
                monitor: monitor,
                title: "网络",
                subtitle: "配置点击网络图标后显示的卡片与顺序",
                metric: .network,
                cardsKeyPath: \.network.cards
            )
        default:
            ScrollView {
                scrollableContent(for: current)
                    .padding(.horizontal, GlassSpacing.pageHorizontal)
                    .padding(.top, GlassSpacing.pageTop)
                    .padding(.bottom, GlassSpacing.pageBottom)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    @ViewBuilder
    private func scrollableContent(for section: SettingsSection) -> some View {
        switch section {
        case .dashboard:
            DashboardView(
                monitor: monitor,
                settingsStore: store,
                tokenUsage: tokenUsage,
                onSelectSection: { target in
                    navigation.selection = target
                }
            )
        case .hardwareMonitor:
            HardwareMonitorSettingsView(
                store: store,
                monitor: monitor,
                tokenUsage: tokenUsage
            )
        case .radial:
            RadialLauncherSettingsView(store: store)
        case .screenshot:
            ScreenshotSettingsView(store: store)
        case .tokens:
            TokenUsageSettingsView(store: store, tokenUsage: tokenUsage)
        case .mouse:
            MouseSettingsView(store: store, controller: mouse)
        case .general:
            GeneralSettingsView(store: store)
        case .cpu, .memory, .disk, .network:
            EmptyView()
        }
    }

    /// Subtle atmospheric backdrop behind L2 Crystalline Cards so specular
    /// borders and top glows read crisply in both Light and Dark Mode.
    private var detailCanvasBackground: some View {
        ZStack(alignment: .topLeading) {
            Color(nsColor: .windowBackgroundColor)
            LinearGradient(
                colors: colorScheme == .dark
                    ? [
                        Color.white.opacity(0.025),
                        Color.clear
                    ]
                    : [
                        Color(red: 235 / 255, green: 240 / 255, blue: 248 / 255).opacity(0.45),
                        Color.clear
                    ],
                startPoint: .top,
                endPoint: .bottom
            )
            .frame(height: 240)
        }
        .ignoresSafeArea()
    }
}

/// Sidebar of the settings window: the dashboard stands alone; the hardware
/// pages (monitor controls first), feature pages, and the app-level general
/// page live in their own groups.
struct SettingsSidebarView: View {
    @Environment(\.colorScheme) private var colorScheme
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
        let accent = section.accent(for: colorScheme)
        return HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                    .fill(accent.opacity(colorScheme == .dark ? 0.22 : 0.14))
                Image(systemName: section.symbolName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accent)
            }
            .frame(width: 21, height: 21)

            Text(section.title)
                .font(.system(size: 13))
        }
        .padding(.vertical, 1.5)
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

    func accent(for colorScheme: ColorScheme) -> Color {
        switch self {
        case .dashboard, .hardwareMonitor, .cpu:
            return GlassPalette.cpuAccent(for: colorScheme)
        case .memory:
            return GlassPalette.memoryAccent(for: colorScheme)
        case .disk:
            return GlassPalette.diskAccent(for: colorScheme)
        case .network:
            return GlassPalette.networkAccent(for: colorScheme)
        case .radial:
            return GlassPalette.gpuAccent(for: colorScheme)
        case .screenshot:
            return GlassPalette.diskAccent(for: colorScheme)
        case .tokens:
            return GlassPalette.tokensAccent(for: colorScheme)
        case .mouse:
            return GlassPalette.gptAccent(for: colorScheme)
        case .general:
            return .secondary
        }
    }
}
