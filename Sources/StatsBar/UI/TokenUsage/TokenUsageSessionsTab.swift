import SwiftUI

/// Sessions tab of Tokens Usage: explores up to 300 locally scanned sessions
/// with provider filtering, sort order switching, live search, and pagination.
struct TokenUsageSessionsTab: View {
    @Environment(\.colorScheme) private var colorScheme

    let sessions: [TokenSessionRow]
    let isScanning: Bool
    let now: Date

    private enum ProviderFilter: String, CaseIterable, Identifiable {
        case all
        case gpt
        case deepseek
        case antigravity
        case other

        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: return "全部"
            case .gpt: return "ChatGPT"
            case .deepseek: return "DeepSeek"
            case .antigravity: return "Antigravity"
            case .other: return "其他"
            }
        }

        func matches(_ group: TokenProviderGroup) -> Bool {
            switch self {
            case .all: return true
            case .gpt: return group == .gpt
            case .deepseek: return group == .deepseek
            case .antigravity: return group == .antigravity
            case .other: return group == .other
            }
        }
    }

    private enum SortOrder: String, CaseIterable, Identifiable {
        case recent
        case highestTokens

        var id: String { rawValue }

        var title: String {
            switch self {
            case .recent: return "最近活跃"
            case .highestTokens: return "消耗最高"
            }
        }
    }

    @State private var providerFilter: ProviderFilter = .all
    @State private var sortOrder: SortOrder = .recent
    @State private var searchText = ""
    @State private var visibleLimit = 30

    private static let pageStep = 30

    var body: some View {
        let filtered = filteredSessions
        let displayed = Array(filtered.prefix(visibleLimit))
        let maxTokens = max(filtered.map(\.totalTokens).max() ?? 0, 1)
        let runningCount = filtered.filter { isRunning($0) }.count

        VStack(alignment: .leading, spacing: 14) {
            filterToolbar(
                filteredCount: filtered.count,
                totalCount: sessions.count,
                runningCount: runningCount
            )
            sessionsListCard(
                displayed: displayed,
                filteredCount: filtered.count,
                maxTokens: maxTokens
            )
        }
        .onChange(of: providerFilter) { _, _ in visibleLimit = Self.pageStep }
        .onChange(of: sortOrder) { _, _ in visibleLimit = Self.pageStep }
        .onChange(of: searchText) { _, _ in visibleLimit = Self.pageStep }
    }

    private var filteredSessions: [TokenSessionRow] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let matched = sessions.filter { row in
            let group = TokenProviderGroup(provider: row.provider, model: row.model)
            guard providerFilter.matches(group) else { return false }
            guard !query.isEmpty else { return true }
            return row.title.lowercased().contains(query)
                || row.model.lowercased().contains(query)
        }
        switch sortOrder {
        case .recent:
            return matched.sorted { $0.lastEventAt > $1.lastEventAt }
        case .highestTokens:
            return matched.sorted {
                if $0.totalTokens != $1.totalTokens {
                    return $0.totalTokens > $1.totalTokens
                }
                return $0.lastEventAt > $1.lastEventAt
            }
        }
    }

    private func filterToolbar(
        filteredCount: Int,
        totalCount: Int,
        runningCount: Int
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    providerPicker
                    sortPicker
                    searchField
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 10) {
                        providerPicker
                        sortPicker
                        Spacer(minLength: 0)
                    }
                    searchField
                }
            }

            HStack(spacing: 8) {
                Text(
                    filteredCount == totalCount
                        ? "共 \(totalCount) 条会话记录"
                        : "已筛选 \(filteredCount) / \(totalCount) 条会话"
                )
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(.secondary)

                if runningCount > 0 {
                    let runningColor = GlassPalette.memoryAccent(for: colorScheme)
                    HStack(spacing: 4) {
                        Circle()
                            .fill(runningColor)
                            .frame(width: 5, height: 5)
                        Text("\(runningCount) 个运行中")
                            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    }
                    .foregroundStyle(runningColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(
                        runningColor.opacity(colorScheme == .dark ? 0.16 : 0.12),
                        in: Capsule()
                    )
                }

                Spacer()

                if hasActiveFilters {
                    Button("清除筛选") {
                        providerFilter = .all
                        searchText = ""
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(Color.accentColor)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .crystallineCard(cornerRadius: GlassRadius.section, showsTopGlow: false)
    }

    private var providerPicker: some View {
        HStack(spacing: 2) {
            ForEach(ProviderFilter.allCases) { option in
                let selected = providerFilter == option
                Button {
                    providerFilter = option
                } label: {
                    Text(option.title)
                        .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Color.primary : Color.secondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(GlassPalette.cardHoverFill(for: colorScheme))
                            }
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .recessedGlassWell(cornerRadius: GlassRadius.pill)
    }

    private var sortPicker: some View {
        HStack(spacing: 2) {
            ForEach(SortOrder.allCases) { option in
                let selected = sortOrder == option
                Button {
                    sortOrder = option
                } label: {
                    Text(option.title)
                        .font(.system(size: 11.5, weight: selected ? .semibold : .medium))
                        .foregroundStyle(selected ? Color.primary : Color.secondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background {
                            if selected {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(GlassPalette.cardHoverFill(for: colorScheme))
                            }
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(2)
        .recessedGlassWell(cornerRadius: GlassRadius.pill)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            TextField("搜索会话标题或模型…", text: $searchText)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .frame(minWidth: 160, maxWidth: .infinity)
        .recessedGlassWell(cornerRadius: GlassRadius.pill)
    }

    private func sessionsListCard(
        displayed: [TokenSessionRow],
        filteredCount: Int,
        maxTokens: Int64
    ) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if displayed.isEmpty {
                emptyState
            } else {
                ForEach(Array(displayed.enumerated()), id: \.element.id) { index, session in
                    if index > 0 {
                        GlassSectionDivider()
                            .padding(.horizontal, 10)
                    }
                    sessionRow(session, maxTokens: maxTokens)
                }

                let remaining = filteredCount - displayed.count
                if remaining > 0 {
                    GlassSectionDivider()
                        .padding(.horizontal, 10)
                    Button {
                        visibleLimit += Self.pageStep
                    } label: {
                        HStack(spacing: 5) {
                            Text("加载更多（剩余 \(remaining) 条）")
                            Image(systemName: "chevron.down")
                                .font(.system(size: 10, weight: .semibold))
                        }
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .crystallineCard(cornerRadius: GlassRadius.section, showsTopGlow: false)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: sessions.isEmpty ? "tray" : "magnifyingglass")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(.secondary)
            Text(
                sessions.isEmpty
                    ? (isScanning ? "正在整理本地会话记录…" : "暂无会话记录")
                    : "没有匹配的会话记录"
            )
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(.secondary)
            if hasActiveFilters {
                Button("重置筛选条件") {
                    providerFilter = .all
                    searchText = ""
                }
                .controlSize(.small)
                .glassActionButton()
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
    }

    private func sessionRow(_ session: TokenSessionRow, maxTokens: Int64) -> some View {
        let group = TokenProviderGroup(provider: session.provider, model: session.model)
        let color = TokenUsageTheme.color(for: group)
        let running = isRunning(session)
        let fraction = maxTokens > 0
            ? min(max(Double(session.totalTokens) / Double(maxTokens), 0.04), 1.0)
            : 0
        let duration = TokenFormatting.sessionDuration(from: session.firstEventAt, to: session.lastEventAt)
        let tooltip = "\(session.title)\n开始：\(TokenFormatting.dateTime(session.firstEventAt))\n最近：\(TokenFormatting.dateTime(session.lastEventAt))"

        return HStack(alignment: .center, spacing: 10) {
            Circle()
                .fill(
                    running
                        ? GlassPalette.memoryAccent(for: colorScheme)
                        : Color.secondary.opacity(0.4)
                )
                .frame(width: 7, height: 7)

            VStack(alignment: .leading, spacing: 4) {
                Text(session.title)
                    .font(.system(size: 12.5, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)

                HStack(spacing: 6) {
                    Text(group.title)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(color)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(
                            color.opacity(colorScheme == .dark ? 0.16 : 0.13),
                            in: Capsule()
                        )

                    Text(session.model.isEmpty ? "未知模型" : session.model)
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Text("·")
                        .foregroundStyle(.tertiary)

                    Text(TokenFormatting.relativeTime(session.lastEventAt, now: now))
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    if let duration {
                        Text("·")
                            .foregroundStyle(.tertiary)
                        Text("持续 \(duration)")
                            .font(.system(size: 10.5).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            VStack(alignment: .trailing, spacing: 5) {
                Text(TokenFormatting.tokens(session.totalTokens))
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .lineLimit(1)

                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Capsule().fill(GlassPalette.trackFill(for: colorScheme))
                        Capsule()
                            .fill(color)
                            .frame(width: geometry.size.width * fraction)
                    }
                }
                .frame(width: 74, height: 4.5)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .help(tooltip)
    }

    private var hasActiveFilters: Bool {
        providerFilter != .all || !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func isRunning(_ session: TokenSessionRow) -> Bool {
        now.timeIntervalSince(session.lastEventAt) < 5 * 60
    }
}
