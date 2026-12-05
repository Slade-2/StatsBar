import SwiftUI

/// Settings → 硬件 → 硬件监控设置.
struct HardwareMonitorSettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var store: SettingsStore
    @ObservedObject var monitor: SystemMonitor
    @ObservedObject var tokenUsage: TokenUsageStore

    @State private var isConfirmingReset = false

    var body: some View {
        VStack(alignment: .leading, spacing: GlassSpacing.sectionGap) {
            SettingsPageHeader(
                title: "硬件监控设置",
                subtitle: "选择状态栏监控项目并调整图标排布间距",
                symbolName: "slider.horizontal.3",
                accent: GlassPalette.cpuAccent(for: colorScheme)
            )

            statusBarPreviewSection
            metricsSection
            spacingSection
            resetFooter
        }
        .frame(maxWidth: GlassSpacing.readableContentMaxWidth, alignment: .leading)
        .alert("恢复硬件监控默认设置？", isPresented: $isConfirmingReset) {
            Button("取消", role: .cancel) {}
            Button("恢复默认", role: .destructive) {
                store.resetHardwareMonitor()
            }
        } message: {
            Text("仅重置状态栏显示项目、图标间距及 4 个硬件弹窗的卡片布局，不会影响径向菜单、截图、Tokens 或鼠标设置。")
        }
    }

    private var statusBarPreviewSection: some View {
        let spacing = CGFloat(store.settings.iconSpacing)
        let enabledMetrics = store.settings.orderedEnabledMetrics
        let showsTokens = store.settings.tokenUsageEnabled && store.settings.showTokensStatusItem

        return GlassSection(
            "菜单栏实时预览",
            footer: "展示当前启用项目与间距的实际视觉比例（最右侧无多余留白）"
        ) {
            HStack {
                Spacer(minLength: 0)
                HStack(spacing: spacing) {
                    ForEach(enabledMetrics) { metric in
                        previewStatusItem(for: metric)
                    }
                    if showsTokens {
                        previewTokensItem
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .liquidGlassChrome(
                    in: Capsule(),
                    style: .regular,
                    shadowRadius: 8
                )
                .animation(.easeOut(duration: 0.16), value: spacing)
                .animation(.easeOut(duration: 0.18), value: enabledMetrics)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background {
                RoundedRectangle(cornerRadius: GlassRadius.control, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: colorScheme == .dark
                                ? [
                                    GlassPalette.cpuAccent(for: colorScheme).opacity(0.16),
                                    GlassPalette.gpuAccent(for: colorScheme).opacity(0.14),
                                    GlassPalette.networkAccent(for: colorScheme).opacity(0.10)
                                ]
                                : [
                                    GlassPalette.cpuAccent(for: colorScheme).opacity(0.11),
                                    GlassPalette.gpuAccent(for: colorScheme).opacity(0.09),
                                    GlassPalette.networkAccent(for: colorScheme).opacity(0.08)
                                ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
            }
            .overlay {
                RoundedRectangle(cornerRadius: GlassRadius.control, style: .continuous)
                    .strokeBorder(GlassPalette.recessedWellStroke(for: colorScheme), lineWidth: 0.5)
            }
        }
    }

    @ViewBuilder
    private func previewStatusItem(for metric: MonitorMetric) -> some View {
        switch metric {
        case .cpu:
            let cpuText = monitor.metrics.cpu.map { ByteFormatting.percentage($0.total) } ?? "12%"
            let gpuText = monitor.metrics.gpu?.usage.map { ByteFormatting.percentage($0) } ?? "5%"
            HStack(spacing: 3) {
                Image(systemName: metric.symbolName)
                    .font(.system(size: 11, weight: .medium))
                VStack(alignment: .trailing, spacing: 0) {
                    Text(cpuText)
                    Text(gpuText)
                }
                .font(.system(size: 9, weight: .medium).monospacedDigit())
                .lineSpacing(-1)
            }
        case .memory:
            let value = monitor.metrics.memory.map { ByteFormatting.percentage($0.pressure) } ?? "42%"
            HStack(spacing: 3) {
                Image(systemName: metric.symbolName)
                    .font(.system(size: 11, weight: .medium))
                Text(value)
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
            }
        case .disk:
            let value = monitor.metrics.disk.map { ByteFormatting.percentage($0.usage) } ?? "58%"
            HStack(spacing: 3) {
                Image(systemName: metric.symbolName)
                    .font(.system(size: 11, weight: .medium))
                Text(value)
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
            }
        case .network:
            let up = ByteFormatting.compactStatusRate(monitor.metrics.network?.uploadBytesPerSecond ?? 0)
            let down = ByteFormatting.compactStatusRate(monitor.metrics.network?.downloadBytesPerSecond ?? 0)
            VStack(alignment: .trailing, spacing: 0) {
                Text("↑\(up)")
                Text("↓\(down)")
            }
            .font(.system(size: 9, weight: .medium).monospacedDigit())
            .lineSpacing(-1)
        }
    }

    private var previewTokensItem: some View {
        let total = Int64(tokenUsage.snapshot.today.total.counts.total)
        let text = "Σ \(TokenFormatting.compactStatusTokens(total))"
        let color = tokenUsage.snapshot.isAlerting
            ? Color(red: 1, green: 69 / 255, blue: 58 / 255)
            : GlassPalette.tokensAccent(for: colorScheme)
        return Text(text)
            .font(.system(size: 11, weight: .medium).monospacedDigit())
            .foregroundStyle(color)
    }

    private var metricsSection: some View {
        GlassSection(
            "显示项目",
            footer: "至少需要保留一个硬件状态栏项；Tokens 图标开关位于「功能 → Tokens 用量」。"
        ) {
            VStack(spacing: 8) {
                ForEach(Array(MonitorMetric.allCases.enumerated()), id: \.element.id) { index, metric in
                    if index > 0 {
                        GlassSectionDivider()
                    }
                    GlassSettingRow(
                        metric.title,
                        subtitle: metricSubtitle(metric),
                        symbolName: metric.symbolName,
                        accent: metricAccent(metric)
                    ) {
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
                        .help(isLastEnabledMetric(metric) ? "至少保留一个硬件状态栏项" : "在菜单栏显示或隐藏 \(metric.title)")
                    }
                }
            }
        }
    }

    private var spacingSection: some View {
        GlassSection("图标间距") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("相邻项目额外间距")
                        .font(.system(size: 13))
                    Spacer()
                    Text("\(Int(store.settings.iconSpacing)) pt")
                        .font(.system(size: 12, weight: .semibold).monospacedDigit())
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .recessedGlassWell(cornerRadius: GlassRadius.pill)
                }
                Slider(
                    value: Binding(
                        get: { store.settings.iconSpacing },
                        set: { value in store.update { $0.iconSpacing = value } }
                    ),
                    in: 0...24,
                    step: 1
                )
                HStack {
                    Text("紧凑 0 pt")
                    Spacer()
                    Text("适中 12 pt")
                    Spacer()
                    Text("宽松 24 pt")
                }
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
            }
        }
    }

    private var resetFooter: some View {
        HStack {
            Text("如需重置全软件所有功能与数据，请前往「其他 → 通用」。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            Spacer()
            Button("恢复硬件监控默认…") {
                isConfirmingReset = true
            }
            .glassActionButton()
        }
        .padding(.horizontal, 4)
    }

    private func isLastEnabledMetric(_ metric: MonitorMetric) -> Bool {
        store.settings.enabledMetrics == [metric]
    }

    private func metricSubtitle(_ metric: MonitorMetric) -> String {
        switch metric {
        case .cpu: return "双行显示 CPU 与 GPU 实时使用率"
        case .memory: return "单行显示内存压力百分比"
        case .disk: return "单行显示主磁盘容量使用率"
        case .network: return "双行显示实时上传与下载速率"
        }
    }

    private func metricAccent(_ metric: MonitorMetric) -> Color {
        switch metric {
        case .cpu: return GlassPalette.cpuAccent(for: colorScheme)
        case .memory: return GlassPalette.memoryAccent(for: colorScheme)
        case .disk: return GlassPalette.diskAccent(for: colorScheme)
        case .network: return GlassPalette.networkAccent(for: colorScheme)
        }
    }
}
