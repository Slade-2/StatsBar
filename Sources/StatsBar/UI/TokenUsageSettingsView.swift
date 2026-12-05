import SwiftUI

/// Settings → 功能 → Tokens 用量.
struct TokenUsageSettingsView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var tokenUsage: TokenUsageStore
    @Environment(\.colorScheme) private var colorScheme

    @State private var isConfirmingRescan = false

    private enum Layout {
        static let spacing: CGFloat = 16
        static let summaryColumns = [
            GridItem(
                .adaptive(minimum: 250, maximum: 360),
                spacing: spacing,
                alignment: .top
            )
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: GlassSpacing.sectionGap) {
            header
            monitoringSection
            summarySection
            chartSection
            activitySection
            detailSections
            sourceSection
        }
        .onAppear {
            if store.settings.tokenUsageEnabled {
                tokenUsage.scanNow()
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

    private var snapshot: TokenUsageSnapshot {
        tokenUsage.snapshot
    }

    private var header: some View {
        SettingsPageHeader(
            title: "Tokens 用量",
            subtitle: "统计本机 Codex 会话日志中的 DeepSeek / ChatGPT 消耗，全程只读本地文件",
            symbolName: "chart.bar.xaxis",
            accent: GlassPalette.tokensAccent(for: colorScheme)
        ) {
            Toggle(
                "启用 Tokens 用量监控",
                isOn: binding(\.tokenUsageEnabled)
            )
            .labelsHidden()
            .toggleStyle(.switch)
            .help("开启或关闭 Tokens 用量监控")
        }
    }

    private var monitoringSection: some View {
        let thresholdRange = AppSettings.tokenUsageQuotaAlertThresholdRange
        let isEnabled = store.settings.tokenUsageEnabled
        let alertsEnabled = store.settings.tokenUsageAlertsEnabled

        return GlassSection(
            "监控与预警",
            footer: isEnabled
                ? "每 60 秒增量扫描一次日志；打开本页或仪表盘时补扫一次。"
                : "已停用：暂停增量扫描，仪表盘 Tokens 卡隐藏，下方仅保留历史统计。"
        ) {
            VStack(alignment: .leading, spacing: 10) {
                GlassSettingRow(
                    "在状态栏显示 Tokens 图标",
                    subtitle: "顶部菜单栏展示今日总量，点击查看会话与额度摘要",
                    symbolName: "menubar.rectangle",
                    accent: GlassPalette.tokensAccent(for: colorScheme)
                ) {
                    Toggle("", isOn: binding(\.showTokensStatusItem))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                GlassSectionDivider()

                GlassSettingRow(
                    "状态栏用量预警",
                    subtitle: "GPT 剩余额度低于阈值，或今日用量超过前 7 日均值 2 倍时，状态栏项变红提醒",
                    symbolName: "exclamationmark.triangle",
                    accent: GlassPalette.diskAccent(for: colorScheme)
                ) {
                    Toggle("状态栏用量预警", isOn: binding(\.tokenUsageAlertsEnabled))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("GPT 剩余额度预警阈值")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(store.settings.tokenUsageQuotaAlertThreshold)%")
                            .font(.system(size: 12, weight: .semibold).monospacedDigit())
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2.5)
                            .recessedGlassWell(cornerRadius: GlassRadius.pill)
                    }
                    Slider(
                        value: Binding(
                            get: { Double(store.settings.tokenUsageQuotaAlertThreshold) },
                            set: { value in store.update { $0.tokenUsageQuotaAlertThreshold = Int(value) } }
                        ),
                        in: Double(thresholdRange.lowerBound)...Double(thresholdRange.upperBound),
                        step: 1
                    ) {
                        Text("GPT 剩余额度阈值")
                    }
                    .labelsHidden()
                }
                .padding(.top, 2)
                .glassSectionDisabled(!alertsEnabled)
            }
            .glassSectionDisabled(!isEnabled)
        }
    }

    private var summarySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: Layout.summaryColumns, alignment: .leading, spacing: Layout.spacing) {
                summaryCard(title: "今日", badge: "Today", summary: snapshot.today)
                summaryCard(title: "近 7 天", badge: "7D", summary: snapshot.last7Days)
                summaryCard(title: "近 30 天", badge: "30D", summary: snapshot.last30Days)
            }
            Text(
                "费用为估算：按官方 API 单价（未缓存输入 / 缓存命中输入 / 输出三档）折算；"
                    + "未知模型只统计 tokens、不估费用。若通过 ChatGPT 订阅使用，此费用是 API 等值估算、非实际支出。"
            )
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
        }
    }

    private func summaryCard(title: String, badge: String, summary: TokenRangeSummary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 0)
                Text(badge)
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .recessedGlassWell(cornerRadius: 5)
            }

            HStack(alignment: .firstTextBaseline, spacing: 5) {
                let parts = TokenFormatting.tokensParts(summary.total.counts.total)
                Text(parts.value + parts.unit)
                    .font(.system(size: 27, weight: .bold).monospacedDigit())
                    .animatedNumber(parts.value + parts.unit)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text("tokens")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }

            GlassSectionDivider()

            VStack(alignment: .leading, spacing: 6) {
                ForEach(displayedGroups(in: summary), id: \.self) { group in
                    summaryGroupRow(group, totals: summary.totals(for: group))
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)

            GlassSectionDivider()

            HStack {
                Text("估算费用")
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Text(TokenFormatting.cost(summary.total.estimatedCost))
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .animatedNumber(TokenFormatting.cost(summary.total.estimatedCost))
            }
            .font(.system(size: 11))
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 204, maxHeight: 204, alignment: .topLeading)
        .tokenUsageCard(accent: GlassPalette.tokensAccent(for: colorScheme))
    }

    private func summaryGroupRow(
        _ group: TokenProviderGroup,
        totals: TokenUsageTotals
    ) -> some View {
        let counts = totals.counts
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Circle()
                    .fill(TokenUsageTheme.color(for: group))
                    .frame(width: 6, height: 6)
                Text(group.title)
                    .fontWeight(.medium)
                Spacer(minLength: 4)
                Text(TokenFormatting.tokens(counts.total))
                    .fontWeight(.semibold)
                    .monospacedDigit()
                    .animatedNumber(TokenFormatting.tokens(counts.total))
            }
            .font(.system(size: 11))
            HStack(spacing: 5) {
                smallCount("输入", counts.input)
                smallCount("输出", counts.output)
                smallCount("缓存", counts.cached)
            }
            .font(.system(size: 9))
            .foregroundStyle(.secondary)
        }
    }

    private func smallCount(_ title: String, _ count: Int) -> some View {
        HStack(spacing: 2) {
            Text(title)
            Text(TokenFormatting.compactStatusTokens(Int64(count)))
                .monospacedDigit()
                .animatedNumber(TokenFormatting.compactStatusTokens(Int64(count)))
        }
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func displayedGroups(in summary: TokenRangeSummary) -> [TokenProviderGroup] {
        var groups: [TokenProviderGroup] = [.deepseek, .gpt]
        let other = summary.totals(for: .other).counts
        if other.total > 0 || other.input > 0 || other.output > 0 || other.cached > 0 {
            groups.append(.other)
        }
        return groups
    }

    private var chartSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text("近 30 天每日用量")
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 4)
                providerLegend
            }
            ZStack {
                if snapshot.days30.allSatisfy({ $0.total == 0 }) {
                    Text("暂无数据")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else {
                    TokensMonthlyBarChart(days: snapshot.days30)
                }
            }
            .frame(height: 168)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tokenUsageCard(accent: GlassPalette.tokensAccent(for: colorScheme))
    }

    private var providerLegend: some View {
        HStack(spacing: 10) {
            legendItem("DeepSeek", color: TokenUsageTheme.deepseek)
            legendItem("ChatGPT", color: TokenUsageTheme.gpt)
            legendItem("其他", color: TokenUsageTheme.other)
        }
        .font(.system(size: 10))
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    private func legendItem(_ title: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text(title)
        }
    }

    private var activitySection: some View {
        let activity = snapshot.activity
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("活动热力图")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                HStack(spacing: 4) {
                    Text("近一年 ·")
                        .foregroundStyle(.secondary)
                    HStack(spacing: 2) {
                        Text("连续")
                        Text("\(activity.streakDays)")
                            .animatedNumber("\(activity.streakDays)")
                        Text("天")
                    }
                    .fontWeight(.semibold)
                    .foregroundStyle(GlassPalette.cpuAccent(for: colorScheme))
                }
                .font(.system(size: 11))
                .monospacedDigit()
            }

            TokenActivityHeatmapGrid(activity: activity)

            HStack(alignment: .center, spacing: 12) {
                activityFooter(activity)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .layoutPriority(1)
                Spacer(minLength: 0)
                activityLegend
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tokenUsageCard(accent: GlassPalette.cpuAccent(for: colorScheme))
    }

    private func activityFooter(_ activity: TokenUsageActivity) -> some View {
        let peak = activity.peakDay.map { TokenFormatting.tokens($0.total) } ?? "—"
        let peakDate = activity.peakDay.map { "（\(TokenFormatting.dayLabel($0.date))）" } ?? ""
        return HStack(spacing: 3) {
            Text("近一年")
            Text(TokenFormatting.tokens(activity.yearTotal))
                .monospacedDigit()
                .animatedNumber(TokenFormatting.tokens(activity.yearTotal))
            Text("· 活跃")
            Text("\(activity.activeDays)")
                .monospacedDigit()
                .animatedNumber("\(activity.activeDays)")
            Text("天 · 峰值")
            Text(peak)
                .monospacedDigit()
                .animatedNumber(peak)
            Text(peakDate)
        }
    }

    private var activityLegend: some View {
        HStack(spacing: 3) {
            Text("少")
            ForEach(0..<5, id: \.self) { level in
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(TokenActivityHeatmapGrid.color(for: level, colorScheme: colorScheme))
                    .frame(width: 10, height: 10)
            }
            Text("多")
        }
        .font(.system(size: 10))
        .foregroundStyle(.secondary)
        .fixedSize()
    }

    @ViewBuilder
    private var detailSections: some View {
        if let rateLimit = snapshot.rateLimit, rateLimit.hasWindow {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: Layout.spacing) {
                    rateLimitSection(rateLimit)
                        .frame(width: 296, alignment: .topLeading)
                    modelSection
                        .frame(minWidth: 320, maxWidth: .infinity, alignment: .topLeading)
                }

                VStack(alignment: .leading, spacing: Layout.spacing) {
                    rateLimitSection(rateLimit)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    modelSection
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
        } else {
            modelSection
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private func rateLimitSection(_ rateLimit: RateLimitSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("ChatGPT 额度")
                .font(.system(size: 13, weight: .semibold))
            if let primary = rateLimit.primary {
                rateLimitWindowRow(title: "主窗口", window: primary)
            }
            if let secondary = rateLimit.secondary {
                rateLimitWindowRow(title: "次窗口", window: secondary)
            }
            Text(
                "快照捕获时间：\(TokenFormatting.dateTime(rateLimit.capturedAt))；"
                    + "来自 Codex 日志中最近一次 ChatGPT 会话的 rate_limits，只保留最新值。"
            )
            .font(.system(size: 10))
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .tokenUsageCard(accent: GlassPalette.gptAccent(for: colorScheme))
    }

    private func rateLimitWindowRow(title: String, window: RateLimitWindow) -> some View {
        let windowText = TokenFormatting.windowLabel(minutes: window.windowMinutes)
        let titleText = windowText.map { "\(title)（\($0)）" } ?? title
        let remaining = min(max(100 - window.usedPercent, 0), 100)

        return VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(titleText)
                    .font(.system(size: 11, weight: .semibold))
                Spacer(minLength: 4)
                HStack(spacing: 3) {
                    Text(TokenFormatting.usedPercent(remaining))
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .animatedNumber(TokenFormatting.usedPercent(remaining))
                    Text("剩余")
                        .font(.system(size: 10, weight: .semibold))
                }
            }
            quotaBar(remaining: remaining)
            if let resetsAt = window.resetsAt {
                Text("重置：\(TokenFormatting.dateTime(resetsAt))（本地时区）")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func quotaBar(remaining: Double) -> some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule().fill(GlassPalette.trackFill(for: colorScheme))
                Capsule()
                    .fill(TokenUsageQuotaStyle.tint(forRemaining: remaining))
                    .frame(width: geometry.size.width * min(max(remaining / 100, 0), 1))
                    .animatedBar(remaining)
            }
        }
        .frame(height: 6)
    }

    private var modelSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("按模型明细（近 30 天）")
                .font(.system(size: 13, weight: .semibold))
            if snapshot.models30.isEmpty {
                Text("暂无数据")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
            } else {
                let total = snapshot.models30.reduce(0) { $0 + $1.counts.total }
                VStack(spacing: 9) {
                    ForEach(snapshot.models30) { model in
                        modelRow(model, total: total)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .tokenUsageCard(accent: GlassPalette.gptAccent(for: colorScheme))
    }

    private func modelRow(_ model: TokenModelUsage, total: Int) -> some View {
        let fraction = total > 0 ? min(Double(model.counts.total) / Double(total), 1) : 0
        let share = total > 0 ? Int((fraction * 100).rounded()) : 0
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Circle()
                    .fill(TokenUsageTheme.color(for: model.provider))
                    .frame(width: 6, height: 6)
                Text(model.model)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(model.model)
                Spacer(minLength: 8)
                Text(TokenFormatting.tokens(model.counts.total))
                    .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    .animatedNumber(TokenFormatting.tokens(model.counts.total))
                    .lineLimit(1)
                Text("(\(share)%)")
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 38, alignment: .trailing)
            }
            HStack(spacing: 10) {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(GlassPalette.trackFill(for: colorScheme))
                        Capsule()
                            .fill(TokenUsageTheme.color(for: model.provider))
                            .frame(width: geometry.size.width * fraction)
                            .animatedBar(fraction)
                    }
                }
                .frame(height: 5)
                Text(TokenFormatting.cost(model.estimatedCost))
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .animatedNumber(TokenFormatting.cost(model.estimatedCost))
                    .frame(width: 64, alignment: .trailing)
            }
        }
    }

    private var sourceSection: some View {
        GlassSection(
            "数据来源",
            footer: "全程只读本地文件，不联网、不调用任何 API。"
        ) {
            VStack(alignment: .leading, spacing: 8) {
                sourceRow("日志目录", "~/.codex/sessions、~/.codex/archived_sessions")
                GlassSectionDivider()
                sourceRow("会话文件数", "\(snapshot.stats.fileCount)")
                sourceRow("含 token 数据的会话", "\(snapshot.stats.filesWithUsage)")
                sourceRow("已解析事件数", "\(snapshot.stats.parsedEvents)")
                sourceRow(
                    "上次扫描",
                    snapshot.stats.lastScanAt.map(TokenFormatting.dateTime) ?? "尚未扫描"
                )

                GlassSectionDivider()

                HStack(spacing: 10) {
                    Button("重新扫描…") {
                        isConfirmingRescan = true
                    }
                    .controlSize(.small)
                    .glassActionButton()
                    .disabled(tokenUsage.isScanning)

                    if tokenUsage.isScanning {
                        ProgressView()
                            .controlSize(.small)
                        Text("扫描中…")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    } else {
                        Text("仅建议在数据异常时使用；不含 .zst 压缩归档日志")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.top, 2)
            }
        }
    }

    private func sourceRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 140, alignment: .leading)
            Text(value)
                .font(.system(size: 11, weight: .medium))
                .monospacedDigit()
                .textSelection(.enabled)
        }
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

private struct TokenActivityHeatmapGrid: View {
    let activity: TokenUsageActivity
    @Environment(\.colorScheme) private var colorScheme

    private let columnCount = 53
    private let rowCount = 7
    private let spacing: CGFloat = 3
    private let today = Calendar.current.startOfDay(for: Date())

    var body: some View {
        GeometryReader { geometry in
            let side = min(10, max(8, (geometry.size.width - spacing * 52) / 53))
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .top, spacing: spacing) {
                    ForEach(0..<columnCount, id: \.self) { column in
                        VStack(spacing: spacing) {
                            ForEach(0..<rowCount, id: \.self) { row in
                                activityCell(column: column, row: row, side: side)
                            }
                        }
                    }
                }
                HStack(spacing: spacing) {
                    ForEach(0..<columnCount, id: \.self) { column in
                        Text(monthLabel(for: column))
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .frame(width: side, alignment: .leading)
                    }
                }
            }
        }
        .frame(height: 7 * 10 + 6 * spacing + 4 + 12)
    }

    @ViewBuilder
    private func activityCell(column: Int, row: Int, side: CGFloat) -> some View {
        let index = column * rowCount + row
        if activity.days.indices.contains(index) {
            let day = activity.days[index]
            if day.date <= today {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(Self.color(for: day.level, colorScheme: colorScheme))
                    .frame(width: side, height: side)
                    .help(activityTooltip(for: day))
            } else {
                Color.clear
                    .frame(width: side, height: side)
            }
        } else {
            Color.clear
                .frame(width: side, height: side)
        }
    }

    private func monthLabel(for column: Int) -> String {
        let start = column * rowCount
        let end = min(start + rowCount, activity.days.count)
        guard start < end,
              let firstOfMonth = activity.days[start..<end].first(where: {
                  Calendar.current.component(.day, from: $0.date) == 1
              }) else {
            return ""
        }
        return "\(Calendar.current.component(.month, from: firstOfMonth.date))"
    }

    private func activityTooltip(for day: TokenUsageActivityDay) -> String {
        let components = Calendar.current.dateComponents([.month, .day], from: day.date)
        return "\(components.month ?? 0)月\(components.day ?? 0)日 · \(TokenFormatting.compactStatusTokens(day.total)) tokens"
    }

    static func color(for level: Int, colorScheme: ColorScheme) -> Color {
        GlassPalette.heatmapColor(level: level, colorScheme: colorScheme)
    }
}
