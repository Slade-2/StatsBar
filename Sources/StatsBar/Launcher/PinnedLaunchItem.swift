import Foundation

enum PinnedLaunchKind: Codable, Equatable {
    case app(bookmark: Data)
    case web(url: URL)
}

struct PinnedLaunchItem: Identifiable, Codable, Equatable {
    var id: UUID
    var name: String
    var kind: PinnedLaunchKind

    init(id: UUID = UUID(), name: String, kind: PinnedLaunchKind) {
        self.id = id
        self.name = name
        self.kind = kind
    }
}

struct RadialLauncherSettings: Codable, Equatable {
    var enabled = true
    var pinnedItems: [PinnedLaunchItem] = []

    static let maxItemCount = 12
}
