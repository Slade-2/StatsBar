import Foundation

enum PinnedLaunchKind: Codable, Equatable {
    case app(bookmark: Data)
    case web(url: URL)
}

struct PinnedLaunchItem: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var kind: PinnedLaunchKind
    var customIconName: String?

    init(
        id: UUID = UUID(),
        name: String,
        kind: PinnedLaunchKind,
        customIconName: String? = nil
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.customIconName = customIconName
    }
}

struct RadialLauncherSettings: Codable, Equatable {
    var enabled = true
    var pinnedItems: [PinnedLaunchItem] = []
    var hotkey = HotkeyConfig.default

    static let maxItemCount = 12

    init() {}

    private enum CodingKeys: String, CodingKey {
        case enabled
        case pinnedItems
        case hotkey
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        pinnedItems = try container.decodeIfPresent(
            [PinnedLaunchItem].self,
            forKey: .pinnedItems
        ) ?? []
        hotkey = try container.decodeIfPresent(HotkeyConfig.self, forKey: .hotkey) ?? .default
    }
}
