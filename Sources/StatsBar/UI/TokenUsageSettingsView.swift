import SwiftUI

/// Settings → 功能 → Tokens 用量.
struct TokenUsageSettingsView: View {
    @ObservedObject var store: SettingsStore
    @ObservedObject var tokenUsage: TokenUsageStore
    @Environment(\.colorScheme) private var colorScheme

    private enum Layout {
        static let cardWidth: CGFloat = 290
        static let spacing: CGFloat = 16
        static let wrapColumns = [
            GridItem(
                .adaptive(minimum: cardWidth, maximum: cardWidth),
                spacing: spacing,
                alignment: .top
            )
        ]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            title
            enableSection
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
    }

    private var snapshot: TokenUsageSnapshot {
        tokenUsage.snapshot
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Tokens 用量")
                .font(.system(size: 22, weight: .semibold))
            Text("统计本机 Codex 会话日志中的 DeepSeek / ChatGPT token 消耗，只读本地文件")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
        }
    }

    private var enableSection: some View {
        let thresholdRange = AppSettings.tokenUsageQuotaAlertThresholdRange
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Tokens 用量监控")
                Spacer()
                Toggle("", isOn: binding(\.tokenUsageEnabled))
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            Text(
                store.settings.tokenUsageEnabled
                    ? "每 60 秒增量扫描一次日志；打开本页或仪表盘时补扫一次。"
                    : "已停用：暂停扫描，仪表盘 Tokens 卡隐藏。"
            )
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            HStack {
                Text("在状态栏显示 Tokens 图标")
                Spacer()
                Toggle("", isOn: binding(\.showTokensStatusItem))
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            HStack {
                Text("状态栏用量预警")
                Spacer()
                Toggle("状态栏用量预警", isOn: binding(\.tokenUsageAlertsEnabled))
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            Text("GPT 剩余额度低于阈值，或今日用量异常升高时，状态栏 Tokens 项会变红。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            HStack {
                Text("GPT 剩余额度阈值")
                Spacer()
                Text("\(store.settings.tokenUsageQuotaAlertThreshold)%")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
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
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tokenUsageCard()
    }

    private var summarySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: Layout.wrapColumns, alignment: .leading, spacing: Layout.spacing) {
                summaryCard(title: "今日", summary: snapshot.today)
                summaryCard(title: "近 7 天", summary: snapshot.last7Days)
                summaryCard(title: "近 30 天", summary: snapshot.last30Days)
            }
            Text(
                "费用为估算：按官方 API 单价（未缓存输入 / 缓存命中输入 / 输出三档）折算；"
                    + "未知模型只统计 tokens、不估费用。若通过 ChatGPT 订阅使用，此费用是 API 等值估算、非实际支出。"
            )
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
        }
    }

    private func summaryCard(title: String, summary: TokenRangeSummary) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 0)
                Text(TokenFormatting.cost(summary.total.estimatedCost))
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .animatedNumber(TokenFormatting.cost(summary.total.estimatedCost))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            HStack(alignment: .firstTextBaseline, spacing: 5) {
                let parts = TokenFormatting.tokensParts(summary.total.counts.total)
                Text(parts.value + parts.unit)
                    .font(.system(size: 26, weight: .semibold).monospacedDigit())
                    .animatedNumber(parts.value + parts.unit)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text("tokens")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }

            Rectangle()
                .fill(Color.primary.opacity(0.09))
                .frame(height: 0.5)

            VStack(alignment: .leading, spacing: 6) {
                ForEach(displayedGroups(in: summary), id: \.self) { group in
                    summaryGroupRow(group, totals: summary.totals(for: group))
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)

            HStack {
                Text("合计费用")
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
        .frame(width: Layout.cardWidth, height: 200, alignment: .topLeading)
        .tokenUsageCard(accent: TokenUsageTheme.deepseek)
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
        VStack(alignment: .leading, spacing: 8) {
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
            .frame(height: 160)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tokenUsageCard(accent: TokenUsageTheme.deepseek)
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
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("活动")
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
                    .fontWeight(.medium)
                    .foregroundStyle(Color.accentColor)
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
        .tokenUsageCard(accent: Color.accentColor)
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
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(TokenActivityHeatmapGrid.color(for: level, colorScheme: colorScheme))
                    .frame(width: 10, height: 10)
            }
            Text("多")
        }
        .font(.system(size: 10))
        .foregroundStyle(.secondary)
        .fixedSize()
    }

    private var detailSections: some View {
        LazyVGrid(columns: Layout.wrapColumns, alignment: .leading, spacing: Layout.spacing) {
            if let rateLimit = snapshot.rateLimit, rateLimit.hasWindow {
                rateLimitSection(rateLimit)
            }
            modelSection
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
        .frame(width: Layout.cardWidth, alignment: .topLeading)
        .tokenUsageCard(accent: TokenUsageTheme.gpt)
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
                Capsule().fill(Color.primary.opacity(0.10))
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
                ForEach(snapshot.models30) { model in
                    modelRow(model, total: total)
                }
            }
        }
        .padding(14)
        .frame(width: Layout.cardWidth, alignment: .topLeading)
        .tokenUsageCard(accent: TokenUsageTheme.gpt)
    }

    private func modelRow(_ model: TokenModelUsage, total: Int) -> some View {
        let fraction = total > 0 ? min(Double(model.counts.total) / Double(total), 1) : 0
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(model.model)
                    .font(.system(size: 10, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(model.model)
                Spacer(minLength: 4)
                Text(TokenFormatting.tokens(model.counts.total))
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .animatedNumber(TokenFormatting.tokens(model.counts.total))
                    .lineLimit(1)
            }
            HStack(spacing: 8) {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.10))
                        Capsule()
                            .fill(TokenUsageTheme.color(for: model.provider))
                            .frame(width: geometry.size.width * fraction)
                            .animatedBar(fraction)
                    }
                }
                .frame(height: 4)
                Text(TokenFormatting.cost(model.estimatedCost))
                    .font(.system(size: 9).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .animatedNumber(TokenFormatting.cost(model.estimatedCost))
                    .frame(width: 56, alignment: .trailing)
            }
        }
    }

    private var sourceSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("数据来源")
                .font(.system(size: 13, weight: .semibold))
            sourceRow("日志目录", "~/.codex/sessions、~/.codex/archived_sessions")
            sourceRow("会话文件数", "\(snapshot.stats.fileCount)")
            sourceRow("含 token 数据的会话", "\(snapshot.stats.filesWithUsage)")
            sourceRow("已解析事件数", "\(snapshot.stats.parsedEvents)")
            sourceRow(
                "上次扫描",
                snapshot.stats.lastScanAt.map(TokenFormatting.dateTime) ?? "尚未扫描"
            )

            HStack(spacing: 10) {
                Button("重新扫描") {
                    tokenUsage.rescanAll()
                }
                .disabled(tokenUsage.isScanning)
                if tokenUsage.isScanning {
                    ProgressView()
                        .controlSize(.small)
                    Text("扫描中…")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                } else {
                    Text("重新扫描会清空已聚合状态并全量重读日志")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.top, 2)

            Text("全程只读本地文件，不联网、不调用任何 API。")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tokenUsageCard()
    }

    private func sourceRow(_ label: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .frame(width: 140, alignment: .leading)
            Text(value)
                .font(.system(size: 11, weight: .medium))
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
                RoundedRectangle(cornerRadius: 2, style: .continuous)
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
        let shades: [UInt32] = colorScheme == .dark
            ? [0x202B39, 0x1D3B55, 0x255A83, 0x3284BB, 0x59A9F2]
            : [0x18324A, 0x1C4B70, 0x256B9B, 0x3F91C5, 0x73BAE8]
        let hex = shades[min(max(level, 0), shades.count - 1)]
        return Color(
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}
