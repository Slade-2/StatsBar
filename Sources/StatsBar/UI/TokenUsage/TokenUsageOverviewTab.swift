import SwiftUI

/// Overview tab of Tokens Usage: high-signal Bento summary (Today / Last 30D /
/// ChatGPT Quota), range-linked trend & breakdown analytics (cache hit rate
/// focused, no estimated cost clutter), and yearly activity heatmap.
struct TokenUsageOverviewTab: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    let snapshot: TokenUsageSnapshot
    let quotaThreshold: Int
    let antigravityEnabled: Bool
    let isFetchingAntigravityQuota: Bool
    let antigravityQuotaError: String?
    let now: Date
    @Binding var selectedRange: TokenUsageRange
    let onOpenSettings: () -> Void

    @State private var isModelsExpanded = false

    private static let heroColumns = [
        GridItem(.adaptive(minimum: 240, maximum: 380), spacing: 14, alignment: .top)
    ]
    private static let antigravityBucketColumns = [
        GridItem(.adaptive(minimum: 160, maximum: 280), spacing: 10, alignment: .top)
    ]
    private static let antigravityBucketSpecs: [(id: String, title: String)] = [
        ("gemini-weekly", "Gemini 周"),
        ("gemini-5h", "Gemini 5 小时"),
        ("3p-weekly", "Claude/GPT 周"),
        ("3p-5h", "Claude/GPT 5 小时")
    ]
    private static let collapsedModelLimit = 6

    var body: some View {
        VStack(alignment: .leading, spacing: GlassSpacing.sectionGap) {
            if snapshot.isAlerting {
                alertBanner
            }
            heroBentoSection
            if snapshot.antigravityQuota != nil || antigravityEnabled {
                antigravityQuotaSection
            }
            analyticsSection
            activitySection
        }
        .onChange(of: selectedRange) { _, _ in
            isModelsExpanded = false
        }
    }

    // MARK: - Alert Banner (Conditional)

    private var alertBanner: some View {
        let alertColor = Color(red: 1, green: 69 / 255, blue: 58 / 255)
        return HStack(spacing: 10) {
            GlassStatusBadge(
                text: "用量预警",
                symbolName: "exclamationmark.triangle.fill",
                tone: .critical
            )

            Text(alertReasonText)
                .font(.system(size: 12))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 8)

            Button("调整阈值") {
                onOpenSettings()
            }
            .controlSize(.small)
            .glassActionButton()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .crystallineCard(
            accent: alertColor,
            cornerRadius: GlassRadius.section,
            showsTopGlow: true
        )
    }

    private var alertReasonText: String {
        let state = snapshot.alertState
        var reasons: [String] = []
        if state.isQuotaAlerting, let remaining = snapshot.rateLimit?.primaryRemainingPercent {
            reasons.append("ChatGPT 主窗口剩余 \(TokenFormatting.usedPercent(remaining))（低于阈值 \(quotaThreshold)%）")
        }
        if state.isUsageAlerting {
            let todayText = TokenFormatting.tokens(snapshot.today.total.counts.total)
            if let avg = state.sevenDayAverage, avg > 0 {
                reasons.append("今日用量 \(todayText) 已超前 7 日均值（\(TokenFormatting.tokens(avg))）的 2 倍")
            } else {
                reasons.append("今日用量 \(todayText) 出现显著突增")
            }
        }
        return reasons.isEmpty ? "当前状态栏已触发用量预警提醒。" : reasons.joined(separator: "；")
    }

    // MARK: - Hero 3-Card Bento

    private var heroBentoSection: some View {
        LazyVGrid(columns: Self.heroColumns, alignment: .leading, spacing: 14) {
            todayHeroCard
            last30DaysHeroCard
            if let rateLimit = snapshot.rateLimit, rateLimit.hasWindow {
                quotaHeroCard(rateLimit)
            } else {
                streakFallbackHeroCard
            }
        }
    }

    private var todayHeroCard: some View {
        let summary = snapshot.today
        let counts = summary.total.counts
        let parts = TokenFormatting.tokensParts(counts.total)
        let cacheRateText = TokenFormatting.cacheHitPercent(counts.cacheHitRate)
        let delta = todayVsAverageDelta

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                Text("今日消耗")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if let delta {
                    Text(delta.label)
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(delta.isHigh ? GlassPalette.diskAccent(for: colorScheme) : .secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(
                            delta.isHigh
                                ? GlassPalette.diskAccent(for: colorScheme).opacity(colorScheme == .dark ? 0.18 : 0.12)
                                : GlassPalette.recessedWellFill(for: colorScheme),
                            in: Capsule()
                        )
                } else {
                    Text("Today")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .recessedGlassWell(cornerRadius: 6)
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(parts.value + parts.unit)
                    .font(.system(size: 28, weight: .bold).monospacedDigit())
                    .animatedNumber(parts.value + parts.unit)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text("tokens")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }

            Spacer(minLength: 0)

            HStack(spacing: 6) {
                Text("缓存命中 \(cacheRateText)")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.primary)
                Spacer(minLength: 4)
                Text("输出 \(TokenFormatting.compactStatusTokens(Int64(counts.output)))")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            ProviderProportionBar(summary: summary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 132, maxHeight: 132, alignment: .topLeading)
        .tokenUsageCard(accent: GlassPalette.tokensAccent(for: colorScheme))
    }

    private var last30DaysHeroCard: some View {
        let summary = snapshot.last30Days
        let counts = summary.total.counts
        let parts = TokenFormatting.tokensParts(counts.total)
        let cacheRateText = TokenFormatting.cacheHitPercent(counts.cacheHitRate)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                Text("近 30 天")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Text("30D")
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .recessedGlassWell(cornerRadius: 6)
            }

            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(parts.value + parts.unit)
                    .font(.system(size: 28, weight: .bold).monospacedDigit())
                    .animatedNumber(parts.value + parts.unit)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text("tokens")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }

            Spacer(minLength: 0)

            HStack(spacing: 6) {
                Text("缓存命中 \(cacheRateText)")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.primary)
                Spacer(minLength: 4)
                Text("输出 \(TokenFormatting.compactStatusTokens(Int64(counts.output)))")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            TokenTypeProportionBar(counts: counts)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 132, maxHeight: 132, alignment: .topLeading)
        .tokenUsageCard(accent: GlassPalette.cpuAccent(for: colorScheme))
    }

    private func quotaHeroCard(_ rateLimit: RateLimitSnapshot) -> some View {
        let primary = rateLimit.primary ?? rateLimit.secondary
        let secondary = rateLimit.primary != nil ? rateLimit.secondary : nil
        let remaining = primary.map { min(max(100 - $0.usedPercent, 0), 100) } ?? 0
        let tint = TokenUsageQuotaStyle.tint(forRemaining: remaining)
        let title = primary.map { quotaWindowTitle($0.windowMinutes) } ?? "ChatGPT 额度"

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                Text(title)
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if let secondary {
                    let secRemaining = min(max(100 - secondary.usedPercent, 0), 100)
                    Text("次窗口 \(TokenFormatting.usedPercent(secRemaining))")
                        .font(.system(size: 10, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .recessedGlassWell(cornerRadius: 6)
                } else {
                    Text("ChatGPT")
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(GlassPalette.gptAccent(for: colorScheme))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(
                            GlassPalette.gptAccent(for: colorScheme).opacity(colorScheme == .dark ? 0.18 : 0.12),
                            in: Capsule()
                        )
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(TokenFormatting.usedPercent(remaining))
                    .font(.system(size: 28, weight: .bold).monospacedDigit())
                    .foregroundStyle(tint)
                    .animatedNumber(TokenFormatting.usedPercent(remaining))
                Text("剩余")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }

            Spacer(minLength: 0)

            HStack(spacing: 6) {
                Text(TokenFormatting.relativeReset(primary?.resetsAt, now: now))
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
            }

            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(GlassPalette.trackFill(for: colorScheme))
                    Capsule()
                        .fill(tint)
                        .frame(width: geometry.size.width * min(max(remaining / 100, 0), 1))
                        .animatedBar(remaining)
                }
            }
            .frame(height: 6)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 132, maxHeight: 132, alignment: .topLeading)
        .tokenUsageCard(accent: GlassPalette.gptAccent(for: colorScheme))
        .help("捕获于 \(TokenFormatting.dateTime(rateLimit.capturedAt))，来自最近一次 ChatGPT 会话日志")
    }

    /// Graceful fallback for the 3rd Bento slot when no ChatGPT rate-limit
    /// snapshot has been captured (e.g. DeepSeek-only users).
    private var streakFallbackHeroCard: some View {
        let activity = snapshot.activity
        let sevenDayAvg = snapshot.alertState.sevenDayAverage
        let avgText = sevenDayAvg.map { TokenFormatting.tokens($0) } ?? "—"

        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center, spacing: 6) {
                Text("活跃与日均")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Text("近一年")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .recessedGlassWell(cornerRadius: 6)
            }

            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("\(activity.streakDays)")
                    .font(.system(size: 28, weight: .bold).monospacedDigit())
                    .foregroundStyle(GlassPalette.memoryAccent(for: colorScheme))
                    .animatedNumber("\(activity.streakDays)")
                Text("天连续活跃")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }

            Spacer(minLength: 0)

            HStack(spacing: 6) {
                Text("前 7 日均值 \(avgText)")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(.primary)
                Spacer(minLength: 4)
                Text("活跃 \(activity.activeDays) 天")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            GeometryReader { geometry in
                let ratio = min(max(Double(activity.activeDays) / 365.0, 0), 1)
                ZStack(alignment: .leading) {
                    Capsule().fill(GlassPalette.trackFill(for: colorScheme))
                    Capsule()
                        .fill(GlassPalette.memoryAccent(for: colorScheme))
                        .frame(width: geometry.size.width * ratio)
                        .animatedBar(ratio)
                }
            }
            .frame(height: 6)
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 132, maxHeight: 132, alignment: .topLeading)
        .tokenUsageCard(accent: GlassPalette.memoryAccent(for: colorScheme))
    }

    // MARK: - Antigravity Quota Section

    private var antigravityQuotaSection: some View {
        let accent = GlassPalette.antigravityAccent(for: colorScheme)
        let quota = snapshot.antigravityQuota

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 8) {
                Circle()
                    .fill(accent)
                    .frame(width: 7, height: 7)
                Text("Antigravity 额度")
                    .font(.system(size: 13, weight: .semibold))
                if let quota, quota.isStale {
                    GlassStatusBadge(
                        text: "已过期",
                        symbolName: "exclamationmark.triangle.fill",
                        tone: .warning
                    )
                    .help(quota.lastError ?? "上次刷新失败，当前显示缓存读数")
                }
                Spacer(minLength: 8)
                if isFetchingAntigravityQuota {
                    HStack(spacing: 5) {
                        ProgressView()
                            .controlSize(.small)
                        Text("刷新中…")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                } else if let quota {
                    Text("更新于 \(TokenFormatting.relativeTime(quota.fetchedAt, now: now))")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .help("抓取于 \(TokenFormatting.dateTime(quota.fetchedAt))，来自 agy usage（每 15 分钟自动刷新）")
                } else {
                    Text("来源：agy usage")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }

            if let quota, quota.hasBuckets {
                LazyVGrid(columns: Self.antigravityBucketColumns, alignment: .leading, spacing: 10) {
                    ForEach(Self.antigravityBucketSpecs, id: \.id) { spec in
                        antigravityBucketTile(
                            title: spec.title,
                            bucket: quota.bucket(id: spec.id),
                            isStale: quota.isStale
                        )
                    }
                }
            } else if isFetchingAntigravityQuota {
                Text("正在通过 agy usage 获取 Antigravity 额度…")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 4)
            } else {
                HStack(spacing: 8) {
                    Text(antigravityQuotaError.map { "暂无法获取 Antigravity 额度（\($0)）" } ?? "尚未获取 Antigravity 额度")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                    Spacer(minLength: 4)
                    Button("前往设置") {
                        onOpenSettings()
                    }
                    .controlSize(.small)
                    .glassActionButton()
                }
                .padding(.vertical, 2)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tokenUsageCard(accent: accent)
    }

    private func antigravityBucketTile(
        title: String,
        bucket: AntigravityQuotaBucket?,
        isStale: Bool
    ) -> some View {
        let remaining = bucket?.remainingPercent
        let tint = remaining.map { TokenUsageQuotaStyle.tint(forRemaining: $0) } ?? .secondary
        let percentText = remaining.map(TokenFormatting.usedPercent) ?? "—"
        let resetText: String
        if let resetsAt = bucket?.resetsAt {
            resetText = TokenFormatting.relativeReset(resetsAt, now: now)
        } else {
            resetText = "—"
        }

        return VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(percentText)
                    .font(.system(size: 14, weight: .bold).monospacedDigit())
                    .foregroundStyle(isStale ? tint.opacity(0.75) : tint)
                    .animatedNumber(percentText)
            }

            GeometryReader { geometry in
                let ratio = min(max((remaining ?? 0) / 100, 0), 1)
                ZStack(alignment: .leading) {
                    Capsule().fill(GlassPalette.trackFill(for: colorScheme))
                    if remaining != nil {
                        Capsule()
                            .fill(isStale ? tint.opacity(0.65) : tint)
                            .frame(width: geometry.size.width * ratio)
                            .animatedBar(ratio)
                    }
                }
            }
            .frame(height: 5)

            Text(resetText)
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .recessedGlassWell(cornerRadius: GlassRadius.pill)
    }

    // MARK: - Range-Linked Analytics

    private var analyticsSection: some View {
        let rangeSummary = selectedRange.summary(in: snapshot)
        let dailySeries = selectedRange.dailySeries(in: snapshot)
        let models = selectedRange.models(in: snapshot)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                Text("周期分析")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                rangePicker
            }
            .padding(.horizontal, 2)

            if let days = dailySeries {
                trendChartCard(days: days)
            }

            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 14) {
                    providerBreakdownCard(summary: rangeSummary, stretchesHeight: true)
                        .frame(width: 312, alignment: .topLeading)
                    modelLeaderboardCard(
                        models: models,
                        total: rangeSummary.total.counts.total,
                        stretchesHeight: true
                    )
                    .frame(minWidth: 320, maxWidth: .infinity, alignment: .topLeading)
                }
                .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 14) {
                    providerBreakdownCard(summary: rangeSummary, stretchesHeight: false)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    modelLeaderboardCard(
                        models: models,
                        total: rangeSummary.total.counts.total,
                        stretchesHeight: false
                    )
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
        }
    }

    private var rangePicker: some View {
        HStack(spacing: 2) {
            ForEach(TokenUsageRange.allCases) { range in
                let isSelected = selectedRange == range
                Button {
                    if reduceMotion {
                        selectedRange = range
                    } else {
                        withAnimation(.easeOut(duration: 0.15)) {
                            selectedRange = range
                        }
                    }
                } label: {
                    Text(range.title)
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(GlassPalette.cardHoverFill(for: colorScheme))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .strokeBorder(
                                                GlassPalette.specularRimGradient(for: colorScheme),
                                                lineWidth: 0.6
                                            )
                                    }
                            }
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2.5)
        .recessedGlassWell(cornerRadius: GlassRadius.pill)
    }

    private func trendChartCard(days: [TokenDayUsage]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Text("\(selectedRange.title)每日用量")
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 4)
                providerLegend
            }
            ZStack {
                if days.allSatisfy({ $0.total == 0 }) {
                    Text("所选周期暂无用量记录")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else {
                    TokensDailyBarChart(days: days)
                }
            }
            .frame(height: 162)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .tokenUsageCard(accent: GlassPalette.tokensAccent(for: colorScheme))
    }

    private func providerBreakdownCard(
        summary: TokenRangeSummary,
        stretchesHeight: Bool
    ) -> some View {
        let counts = summary.total.counts
        let total = counts.total
        let groups = displayedGroups(in: summary)
        let typeTotal = max(counts.input + counts.cached + counts.output, 1)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("提供方与构成")
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 4)
                Text(TokenFormatting.tokens(total))
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            if total == 0 {
                Text("暂无数据")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            } else {
                VStack(alignment: .leading, spacing: 11) {
                    ForEach(groups, id: \.self) { group in
                        providerRow(group, counts: summary.totals(for: group).counts, total: total)
                    }
                }
            }

            if stretchesHeight {
                Spacer(minLength: 8)
            }

            GlassSectionDivider()

            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Text("Token 构成")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("缓存命中 \(TokenFormatting.cacheHitPercent(counts.cacheHitRate))")
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                        .foregroundStyle(GlassPalette.gptAccent(for: colorScheme))
                }

                TokenTypeProportionBar(counts: counts)

                HStack(spacing: 6) {
                    tokenTypeTile(
                        title: "输入",
                        value: counts.input,
                        total: typeTotal,
                        color: GlassPalette.cpuAccent(for: colorScheme)
                    )
                    tokenTypeTile(
                        title: "缓存",
                        value: counts.cached,
                        total: typeTotal,
                        color: GlassPalette.gptAccent(for: colorScheme)
                    )
                    tokenTypeTile(
                        title: "输出",
                        value: counts.output,
                        total: typeTotal,
                        color: GlassPalette.gpuAccent(for: colorScheme)
                    )
                }
            }
        }
        .padding(14)
        .frame(
            maxWidth: .infinity,
            maxHeight: stretchesHeight ? .infinity : nil,
            alignment: .topLeading
        )
        .tokenUsageCard(accent: GlassPalette.tokensAccent(for: colorScheme))
    }

    private func providerRow(
        _ group: TokenProviderGroup,
        counts: TokenUsageCounts,
        total: Int
    ) -> some View {
        let fraction = total > 0 ? min(Double(counts.total) / Double(total), 1) : 0
        let share = total > 0 ? Int((fraction * 100).rounded()) : 0
        let hitRate = TokenFormatting.cacheHitPercent(counts.cacheHitRate)

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Circle()
                    .fill(TokenUsageTheme.color(for: group))
                    .frame(width: 6.5, height: 6.5)
                Text(group.title)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(TokenFormatting.tokens(counts.total))
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .animatedNumber(TokenFormatting.tokens(counts.total))
                    .lineLimit(1)
                Text("(\(share)%)")
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minWidth: 42, alignment: .trailing)
            }

            HStack(spacing: 8) {
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(GlassPalette.trackFill(for: colorScheme))
                        Capsule()
                            .fill(TokenUsageTheme.color(for: group))
                            .frame(width: geometry.size.width * fraction)
                            .animatedBar(fraction)
                    }
                }
                .frame(height: 5)

                Text("缓存 \(hitRate)")
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minWidth: 58, alignment: .trailing)
            }
        }
    }

    private func tokenTypeTile(
        title: String,
        value: Int,
        total: Int,
        color: Color
    ) -> some View {
        let share = value > 0 ? Int((Double(value) / Double(total) * 100).rounded()) : 0
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Circle()
                    .fill(color)
                    .frame(width: 5.5, height: 5.5)
                Text(title)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 2)
                Text("\(share)%")
                    .font(.system(size: 9.5).monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
            Text(TokenFormatting.compactStatusTokens(Int64(value)))
                .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .recessedGlassWell(cornerRadius: GlassRadius.pill)
    }

    private func modelLeaderboardCard(
        models: [TokenModelUsage],
        total: Int,
        stretchesHeight: Bool
    ) -> some View {
        let visibleModels = isModelsExpanded
            ? models
            : Array(models.prefix(Self.collapsedModelLimit))
        let hiddenCount = max(0, models.count - Self.collapsedModelLimit)

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("模型消耗排行（\(selectedRange.title)）")
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 4)
                if !models.isEmpty {
                    Text("共 \(models.count) 个模型")
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            if models.isEmpty {
                Text("所选周期暂无模型记录")
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
            } else {
                let effectiveTotal = total > 0 ? total : models.reduce(0) { $0 + $1.counts.total }
                VStack(spacing: 9) {
                    ForEach(visibleModels) { model in
                        modelRow(model, total: effectiveTotal)
                    }
                }

                if hiddenCount > 0 {
                    Button {
                        withAnimation(.easeOut(duration: 0.18)) {
                            isModelsExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(isModelsExpanded ? "收起模型列表" : "展开其余 \(hiddenCount) 个模型")
                            Image(systemName: isModelsExpanded ? "chevron.up" : "chevron.down")
                                .font(.system(size: 9.5, weight: .semibold))
                        }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 5)
                        .recessedGlassWell(cornerRadius: GlassRadius.pill)
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 2)
                }
            }

            if stretchesHeight {
                Spacer(minLength: 0)
            }
        }
        .padding(14)
        .frame(
            maxWidth: .infinity,
            maxHeight: stretchesHeight ? .infinity : nil,
            alignment: .topLeading
        )
        .tokenUsageCard(accent: GlassPalette.gptAccent(for: colorScheme))
    }

    private func modelRow(_ model: TokenModelUsage, total: Int) -> some View {
        let fraction = total > 0 ? min(Double(model.counts.total) / Double(total), 1) : 0
        let share = total > 0 ? Int((fraction * 100).rounded()) : 0
        let hitRate = TokenFormatting.cacheHitPercent(model.counts.cacheHitRate)

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Circle()
                    .fill(TokenUsageTheme.color(for: model.provider))
                    .frame(width: 6.5, height: 6.5)
                Text(model.model)
                    .font(.system(size: 11.5, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .help(model.model)
                Spacer(minLength: 8)
                Text(TokenFormatting.tokens(model.counts.total))
                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                    .animatedNumber(TokenFormatting.tokens(model.counts.total))
                    .lineLimit(1)
                Text("(\(share)%)")
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minWidth: 42, alignment: .trailing)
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

                Text("缓存 \(hitRate)")
                    .font(.system(size: 10).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                    .frame(minWidth: 64, alignment: .trailing)
            }
        }
    }

    // MARK: - Yearly Activity Heatmap

    private var activitySection: some View {
        let activity = snapshot.activity
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center) {
                Text("年度活跃热力图")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                HStack(spacing: 4) {
                    Text("连续活跃")
                        .foregroundStyle(.secondary)
                    Text("\(activity.streakDays) 天")
                        .fontWeight(.semibold)
                        .foregroundStyle(GlassPalette.cpuAccent(for: colorScheme))
                        .animatedNumber("\(activity.streakDays) 天")
                }
                .font(.system(size: 11).monospacedDigit())
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .recessedGlassWell(cornerRadius: GlassRadius.pill)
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
                    .fill(GlassPalette.heatmapColor(level: level, colorScheme: colorScheme))
                    .frame(width: 10, height: 10)
            }
            Text("多")
        }
        .font(.system(size: 10))
        .foregroundStyle(.secondary)
        .fixedSize()
    }

    // MARK: - Helpers

    private var providerLegend: some View {
        HStack(spacing: 10) {
            legendItem("DeepSeek", color: TokenUsageTheme.deepseek)
            legendItem("ChatGPT", color: TokenUsageTheme.gpt)
            legendItem("Antigravity", color: TokenUsageTheme.antigravity)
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

    private var todayVsAverageDelta: (label: String, isHigh: Bool)? {
        guard let avg = snapshot.alertState.sevenDayAverage, avg > 0 else { return nil }
        let today = Double(snapshot.today.total.counts.total)
        let ratio = (today - Double(avg)) / Double(avg) * 100
        let rounded = Int(ratio.rounded())
        if rounded > 0 {
            return ("较 7 日均值 +\(rounded)%", rounded >= 50)
        } else if rounded < 0 {
            return ("较 7 日均值 \(rounded)%", false)
        }
        return ("持平 7 日均值", false)
    }

    private func quotaWindowTitle(_ minutes: Int?) -> String {
        switch minutes {
        case 300: return "ChatGPT 会话额度"
        case 10_080: return "ChatGPT 每周额度"
        case 43_200: return "ChatGPT 每月额度"
        case let value? where value > 0: return "ChatGPT \(value) 分钟额度"
        default: return "ChatGPT 额度"
        }
    }

    private func displayedGroups(in summary: TokenRangeSummary) -> [TokenProviderGroup] {
        var groups: [TokenProviderGroup] = [.deepseek, .gpt, .antigravity]
        let other = summary.totals(for: .other).counts
        if other.total > 0 || other.input > 0 || other.output > 0 || other.cached > 0 {
            groups.append(.other)
        }
        return groups
    }
}

// MARK: - Supporting Micro Visuals

private struct ProviderProportionBar: View {
    @Environment(\.colorScheme) private var colorScheme
    let summary: TokenRangeSummary

    var body: some View {
        let total = summary.total.counts.total
        GeometryReader { geometry in
            if total <= 0 {
                Capsule().fill(GlassPalette.trackFill(for: colorScheme))
            } else {
                let segments: [(TokenProviderGroup, Int)] = TokenProviderGroup.allCases.compactMap { group in
                    let count = summary.totals(for: group).counts.total
                    return count > 0 ? (group, count) : nil
                }
                HStack(spacing: 1.5) {
                    ForEach(segments, id: \.0) { group, count in
                        let fraction = CGFloat(count) / CGFloat(total)
                        Rectangle()
                            .fill(TokenUsageTheme.color(for: group))
                            .frame(width: max(2, geometry.size.width * fraction))
                    }
                }
                .clipShape(Capsule())
            }
        }
        .frame(height: 6)
    }
}

private struct TokenTypeProportionBar: View {
    @Environment(\.colorScheme) private var colorScheme
    let counts: TokenUsageCounts

    var body: some View {
        let sum = counts.input + counts.cached + counts.output
        GeometryReader { geometry in
            if sum <= 0 {
                Capsule().fill(GlassPalette.trackFill(for: colorScheme))
            } else {
                let items: [(String, Int, Color)] = [
                    ("in", counts.input, GlassPalette.cpuAccent(for: colorScheme)),
                    ("cache", counts.cached, GlassPalette.gptAccent(for: colorScheme)),
                    ("out", counts.output, GlassPalette.gpuAccent(for: colorScheme))
                ].filter { $0.1 > 0 }
                HStack(spacing: 1.5) {
                    ForEach(items, id: \.0) { _, value, color in
                        let fraction = CGFloat(value) / CGFloat(sum)
                        Rectangle()
                            .fill(color)
                            .frame(width: max(2, geometry.size.width * fraction))
                    }
                }
                .clipShape(Capsule())
            }
        }
        .frame(height: 6)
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
            let side = min(12, max(8, floor((geometry.size.width - spacing * 52) / 53)))
            let colSpacing = min(4.5, max(spacing, (geometry.size.width - side * 53) / 52))
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .top, spacing: colSpacing) {
                    ForEach(0..<columnCount, id: \.self) { column in
                        VStack(spacing: spacing) {
                            ForEach(0..<rowCount, id: \.self) { row in
                                activityCell(column: column, row: row, side: side)
                            }
                        }
                    }
                }
                HStack(spacing: colSpacing) {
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
        .frame(height: 7 * 12 + 6 * spacing + 5 + 14)
    }

    @ViewBuilder
    private func activityCell(column: Int, row: Int, side: CGFloat) -> some View {
        let index = column * rowCount + row
        if activity.days.indices.contains(index) {
            let day = activity.days[index]
            if day.date <= today {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(GlassPalette.heatmapColor(level: day.level, colorScheme: colorScheme))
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
}
