import AppKit
import Combine
import Foundation

@MainActor
final class RadialLauncherStore: ObservableObject {
    static let maxItemCount = RadialLauncherSettings.maxItemCount

    @Published private(set) var pinnedItems: [PinnedLaunchItem] = []
    @Published var hoveredItem: PinnedLaunchItem?

    private let settingsStore: SettingsStore
    private var iconCache: [UUID: NSImage] = [:]

    init(settingsStore: SettingsStore) {
        self.settingsStore = settingsStore
    }

    /// Re-reads the pinned list so the ring always matches the current settings.
    func refresh() {
        pinnedItems = Array(
            settingsStore.settings.radialLauncher.pinnedItems.prefix(Self.maxItemCount)
        )
        // Favicons and custom icons are cached on disk, so re-resolve them
        // every time the ring opens to pick up changes made in settings.
        iconCache.removeAll()
        hoveredItem = nil
    }

    func icon(for item: PinnedLaunchItem) -> NSImage {
        if let cached = iconCache[item.id] {
            return cached
        }
        let icon = Self.resolveIcon(for: item)
        iconCache[item.id] = icon
        return icon
    }

    /// Launches the hovered item, or just calls back when nothing is hovered.
    func launchHovered(completion: @escaping () -> Void) {
        guard let item = hoveredItem else {
            completion()
            return
        }
        hoveredItem = nil

        switch item.kind {
        case .app(let bookmark):
            guard let url = Self.resolveApplicationURL(from: bookmark) else {
                completion()
                return
            }
            let accessing = url.startAccessingSecurityScopedResource()
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in
                if accessing {
                    url.stopAccessingSecurityScopedResource()
                }
                DispatchQueue.main.async {
                    completion()
                }
            }

        case .web(let url):
            NSWorkspace.shared.open(url)
            completion()
        }
    }

    static func resolveApplicationURL(from bookmark: Data) -> URL? {
        var isStale = false
        if let url = try? URL(
            resolvingBookmarkData: bookmark,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        ) {
            return url
        }
        return try? URL(
            resolvingBookmarkData: bookmark,
            options: [],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
    }

    private static func resolveIcon(for item: PinnedLaunchItem) -> NSImage {
        switch item.kind {
        case .app(let bookmark):
            if let url = resolveApplicationURL(from: bookmark) {
                return NSWorkspace.shared.icon(forFile: url.path)
            }
            return fallbackIcon()

        case .web:
            return LauncherIconStore.webIcon(for: item)
                ?? LauncherIconStore.defaultWebIcon()
        }
    }

    private static func fallbackIcon() -> NSImage {
        NSImage(
            systemSymbolName: "questionmark.circle",
            accessibilityDescription: nil
        ) ?? NSImage(size: NSSize(width: 32, height: 32))
    }
}
