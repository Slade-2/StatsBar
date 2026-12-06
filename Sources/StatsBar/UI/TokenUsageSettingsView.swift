import SwiftUI

enum TokenUsageTab: String, CaseIterable, Identifiable {
    case overview
    case sessions
    case settings

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "概览"
        case .sessions: return "会话"
        case .settings: return "设置"
        }
    }

    var symbolName: String {
        switch self {
        case .overview: return "chart.bar.xaxis"
        case .sessions: return "text.bubble"
        case .settings: return "slider.horizontal.3"
        }
    }
}

enum TokenUsageRange: String, CaseIterable, Identifiable {
    case today
    case last7Days
    case last30Days
    case monthToDate

    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: return "今日"
        case .last7Days: return "近 7 天"
        case .last30Days: return "近 30 天"
        case .monthToDate: return "本月"
        }
    }

    func summary(in snapshot: TokenUsageSnapshot) -> TokenRangeSummary {
        switch self {
        case .today: return snapshot.today
        case .last7Days: return snapshot.last7Days
        case .last30Days: return snapshot.last30Days
        case .monthToDate: return snapshot.monthToDate
        }
    }

    func dailySeries(in snapshot: TokenUsageSnapshot) -> [TokenDayUsage]? {
        switch self {
        case .today: return nil
        case .last7Days: return snapshot.days7
        case .last30Days: return snapshot.days30
        case .monthToDate: return snapshot.daysMonth
        }
    }

    func models(in snapshot: TokenUsageSnapshot) -> [TokenModelUsage] {
        switch self {
        case .today: return snapshot.modelsToday
        case .last7Days: return snapshot.models7
        case .last30Days: return snapshot.models30
        case .monthToDate: return snapshot.modelsMonth
        }
    }
}

/// Settings → 功能 → Tokens 用量.
/// Structured into three task-focused tabs: Overview (high-frequency glance &
/// analytics), Sessions (searchable 300-session explorer), and Settings
/// (low-frequency preferences & maintenance).
struct TokenUsageSettingsView: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ObservedObject var store: SettingsStore
    @ObservedObject var tokenUsage: TokenUsageStore

    @State private var selectedTab: TokenUsageTab = .overview
    @State private var selectedRange: TokenUsageRange = .last30Days
    @State private var isConfirmingRescan = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { context in
            let runningCount = activeSessionCount(now: context.date)

            VStack(alignment: .leading, spacing: 16) {
                header(now: context.date, runningCount: runningCount)
                tabBar(runningCount: runningCount)
                activeTabContent(now: context.date)
            }
        }
        .onAppear {
            if store.settings.tokenUsageEnabled {
                tokenUsage.scanNow()
                if store.settings.antigravityUsageEnabled {
                    tokenUsage.refreshAntigravityQuotaIfStale()
                }
            }
        }
        .alert("确认重新全量扫描日志？", isPresented: $isConfirmingRescan) {
            Button("取消", role: .cancel) {}
            Button("继续扫描", role: .destructive) {
                tokenUsage.rescanAll()
            }
        } message: {
            Text("重新扫描会清空已聚合的统计记录，并仅重读普通 .jsonl 日志文件（不包含已压缩的 .zst 归档日志），可能导致历史统计总额减少。")
        }
    }

    private func header(now: Date, runningCount: Int) -> some View {
        SettingsPageHeader(
            title: "Tokens 用量",
            subtitle: headerSubtitle(now: now, runningCount: runningCount),
            symbolName: "chart.bar.xaxis",
            accent: GlassPalette.tokensAccent(for: colorScheme)
        ) {
            HStack(spacing: 10) {
                Button {
                    tokenUsage.scanNow()
                } label: {
                    Group {
                        if tokenUsage.isScanning {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.system(size: 12, weight: .medium))
                        }
                    }
                    .frame(width: 26, height: 24)
                }
                .controlSize(.small)
                .glassActionButton()
                .disabled(!store.settings.tokenUsageEnabled || tokenUsage.isScanning)
                .help(tokenUsage.isScanning ? "正在扫描…" : "立即增量扫描本地日志")

                Toggle(
                    "启用 Tokens 用量监控",
                    isOn: Binding(
                        get: { store.settings.tokenUsageEnabled },
                        set: { enabled in store.update { $0.tokenUsageEnabled = enabled } }
                    )
                )
                .labelsHidden()
                .toggleStyle(.switch)
                .help("开启或关闭 Tokens 用量监控")
            }
        }
    }

    private func headerSubtitle(now: Date, runningCount: Int) -> String {
        guard store.settings.tokenUsageEnabled else {
            return "监控已暂停 · 仅展示历史已采集数据"
        }
        if tokenUsage.isScanning {
            return "正在增量同步本地会话日志…"
        }
        let syncText = "上次同步：\(TokenFormatting.relativeTime(tokenUsage.snapshot.stats.lastScanAt, now: now))"
        let sourceNote = store.settings.antigravityUsageEnabled
            ? "本地日志 + agy 额度"
            : "全程只读本地日志"
        if runningCount > 0 {
            return "\(runningCount) 个会话运行中 · \(syncText) · \(sourceNote)"
        }
        return "\(syncText) · \(sourceNote)"
    }

    private func tabBar(runningCount: Int) -> some View {
        HStack(spacing: 3) {
            ForEach(TokenUsageTab.allCases) { tab in
                let isSelected = selectedTab == tab
                Button {
                    if reduceMotion {
                        selectedTab = tab
                    } else {
                        withAnimation(.easeOut(duration: 0.16)) {
                            selectedTab = tab
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: tab.symbolName)
                            .font(.system(size: 11, weight: .semibold))
                        Text(tab.title)
                            .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                        if tab == .sessions && runningCount > 0 {
                            Circle()
                                .fill(GlassPalette.memoryAccent(for: colorScheme))
                                .frame(width: 5.5, height: 5.5)
                        }
                    }
                    .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background {
                        if isSelected {
                            RoundedRectangle(cornerRadius: GlassRadius.pill, style: .continuous)
                                .fill(GlassPalette.cardHoverFill(for: colorScheme))
                                .overlay {
                                    RoundedRectangle(cornerRadius: GlassRadius.pill, style: .continuous)
                                        .strokeBorder(
                                            GlassPalette.specularRimGradient(for: colorScheme),
                                            lineWidth: 0.75
                                        )
                                }
                                .shadow(
                                    color: GlassPalette.cardShadow(for: colorScheme),
                                    radius: 4,
                                    y: 1
                                )
                        }
                    }
                    .contentShape(RoundedRectangle(cornerRadius: GlassRadius.pill, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .recessedGlassWell(cornerRadius: GlassRadius.control)
    }

    @ViewBuilder
    private func activeTabContent(now: Date) -> some View {
        switch selectedTab {
        case .overview:
            TokenUsageOverviewTab(
                snapshot: tokenUsage.snapshot,
                quotaThreshold: store.settings.tokenUsageQuotaAlertThreshold,
                antigravityEnabled: store.settings.tokenUsageEnabled && store.settings.antigravityUsageEnabled,
                isFetchingAntigravityQuota: tokenUsage.isFetchingAntigravityQuota,
                antigravityQuotaError: tokenUsage.antigravityQuotaError,
                now: now,
                selectedRange: $selectedRange,
                onOpenSettings: { selectedTab = .settings }
            )
        case .sessions:
            TokenUsageSessionsTab(
                sessions: tokenUsage.recentSessions,
                isScanning: tokenUsage.isScanning,
                now: now
            )
        case .settings:
            TokenUsagePreferencesTab(
                store: store,
                tokenUsage: tokenUsage,
                onRequestRescan: { isConfirmingRescan = true }
            )
        }
    }

    private func activeSessionCount(now: Date) -> Int {
        tokenUsage.recentSessions.filter {
            now.timeIntervalSince($0.lastEventAt) < 5 * 60
        }.count
    }
}
