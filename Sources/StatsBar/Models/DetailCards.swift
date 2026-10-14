import Foundation

/// A card shown inside a metric popover, identified in settings by its stable
/// raw value so the stored order survives renames of the Swift case.
protocol DetailCard: CaseIterable, Identifiable, Hashable, RawRepresentable
where RawValue == String {
    var title: String { get }
}

extension DetailCard {
    var id: String { rawValue }
}

enum CPUDetailCard: String, DetailCard {
    case ring
    case cpuHistory
    case gpuHistory
    case cores
    case topProcesses

    var title: String {
        switch self {
        case .ring:
            return "圆环卡片"
        case .cpuHistory:
            return "CPU 实时指标"
        case .gpuHistory:
            return "GPU 实时指标"
        case .cores:
            return "核心使用率"
        case .topProcesses:
            return "Top10 CPU 进程"
        }
    }
}

enum MemoryDetailCard: String, DetailCard {
    case history
    case breakdown
    case topProcesses

    var title: String {
        switch self {
        case .history:
            return "实时指标卡片"
        case .breakdown:
            return "内存分类"
        case .topProcesses:
            return "Top10 内存进程"
        }
    }
}

enum DiskDetailCard: String, DetailCard {
    case history
    case topProcesses

    var title: String {
        switch self {
        case .history:
            return "实时指标卡片"
        case .topProcesses:
            return "Top10 磁盘进程"
        }
    }
}

enum NetworkDetailCard: String, DetailCard {
    case history
    case ipInfo
    case topProcesses

    var title: String {
        switch self {
        case .history:
            return "实时指标卡片"
        case .ipInfo:
            return "IP 信息"
        case .topProcesses:
            return "Top10 网络进程"
        }
    }
}

struct CardPreference: Codable, Equatable {
    var id: String
    var visible: Bool
}

/// Ordered, visibility-aware card list for one metric popover.
struct CardPreferences<Card: DetailCard>: Codable, Equatable {
    var entries: [CardPreference]

    init() {
        entries = Card.allCases.map { CardPreference(id: $0.id, visible: true) }
    }

    var visibleCards: [Card] {
        entries.compactMap { entry in
            entry.visible ? Card(rawValue: entry.id) : nil
        }
    }

    var visibleCount: Int {
        entries.filter(\.visible).count
    }

    func isVisible(_ card: Card) -> Bool {
        entries.first { $0.id == card.id }?.visible ?? true
    }

    /// Visibility can only be turned off while another card stays visible.
    mutating func setVisible(_ visible: Bool, for card: Card) {
        guard let index = entries.firstIndex(where: { $0.id == card.id }) else {
            return
        }
        guard visible || visibleCount > 1 else { return }
        entries[index].visible = visible
    }

    /// Applies the order of the currently visible cards (as shown in the
    /// popup preview); hidden cards keep the slots they occupy in the entry
    /// list.
    mutating func applyVisibleOrder(_ visibleOrder: [Card]) {
        let visibleIDs = Set(visibleOrder.map(\.rawValue))
        guard visibleIDs.count == visibleCount,
              visibleIDs == Set(entries.filter(\.visible).map { $0.id }) else {
            return
        }

        var iterator = visibleOrder.makeIterator()
        for index in entries.indices where entries[index].visible {
            guard let next = iterator.next() else { return }
            entries[index].id = next.id
        }
    }

    /// Drops unknown ids, inserts new cards at their catalog position and
    /// guarantees one visible card without changing saved relative order.
    mutating func normalize() {
        var seen: Set<String> = []
        var result: [CardPreference] = []

        for entry in entries {
            guard let card = Card(rawValue: entry.id),
                  !seen.contains(card.id) else {
                continue
            }
            seen.insert(card.id)
            result.append(entry)
        }
        let catalog = Array(Card.allCases)
        for (offset, card) in catalog.enumerated() where !seen.contains(card.id) {
            let laterIDs = Set(catalog.dropFirst(offset + 1).map(\.rawValue))
            let insertionIndex = result.firstIndex { laterIDs.contains($0.id) } ?? result.endIndex
            result.insert(CardPreference(id: card.id, visible: true), at: insertionIndex)
        }
        if !result.isEmpty, !result.contains(where: \.visible) {
            result[0].visible = true
        }
        entries = result
    }
}
