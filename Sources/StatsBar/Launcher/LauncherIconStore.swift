import AppKit
import Foundation

enum LauncherIconStore {
    private static let faviconsDirectory = applicationSupportDirectory
        .appendingPathComponent("StatsBar", isDirectory: true)
        .appendingPathComponent("icons", isDirectory: true)
        .appendingPathComponent("favicons", isDirectory: true)
    private static let customIconsDirectory = applicationSupportDirectory
        .appendingPathComponent("StatsBar", isDirectory: true)
        .appendingPathComponent("icons", isDirectory: true)
        .appendingPathComponent("custom", isDirectory: true)

    static func faviconCacheURL(for siteURL: URL) -> URL? {
        guard let host = siteURL.host?.lowercased(), !host.isEmpty else {
            return nil
        }

        let safeHost = host.unicodeScalars.map { scalar -> Character in
            let isAllowed = scalar.isASCII
                && (CharacterSet.alphanumerics.contains(scalar)
                    || scalar == "."
                    || scalar == "-"
                    || scalar == "_")
            return isAllowed ? Character(String(scalar)) : "_"
        }
        guard !safeHost.isEmpty else { return nil }

        return faviconsDirectory
            .appendingPathComponent(String(safeHost))
            .appendingPathExtension("png")
    }

    static func cachedFavicon(for siteURL: URL) -> NSImage? {
        guard let cacheURL = faviconCacheURL(for: siteURL),
              let image = NSImage(contentsOf: cacheURL),
              isValid(image) else {
            return nil
        }
        return image
    }

    static func saveFaviconPNGData(_ data: Data, for siteURL: URL) throws {
        guard let cacheURL = faviconCacheURL(for: siteURL) else {
            throw LauncherIconStoreError.invalidHost
        }
        try createDirectory(faviconsDirectory)
        try data.write(to: cacheURL, options: .atomic)
    }

    static func customIconFileURL(for itemID: UUID) -> URL {
        customIconsDirectory
            .appendingPathComponent(itemID.uuidString)
            .appendingPathExtension("png")
    }

    @discardableResult
    static func saveCustomIcon(from sourceURL: URL, for itemID: UUID) throws -> String {
        guard let image = NSImage(contentsOf: sourceURL),
              isValid(image),
              let tiffData = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData),
              let pngData = bitmap.representation(using: .png, properties: [:]) else {
            throw LauncherIconStoreError.invalidImage
        }

        try createDirectory(customIconsDirectory)
        let destinationURL = customIconFileURL(for: itemID)
        try pngData.write(to: destinationURL, options: .atomic)
        return destinationURL.lastPathComponent
    }

    static func removeCustomIcon(for itemID: UUID) {
        let customURL = customIconFileURL(for: itemID)
        guard FileManager.default.fileExists(atPath: customURL.path) else { return }
        try? FileManager.default.removeItem(at: customURL)
    }

    static func customIcon(for item: PinnedLaunchItem) -> NSImage? {
        guard case .web = item.kind,
              item.customIconName != nil else {
            return nil
        }
        let customURL = customIconFileURL(for: item.id)
        guard FileManager.default.fileExists(atPath: customURL.path),
              let image = NSImage(contentsOf: customURL),
              isValid(image) else {
            return nil
        }
        return image
    }

    static func webIcon(for item: PinnedLaunchItem) -> NSImage? {
        if let customIcon = customIcon(for: item) {
            return customIcon
        }
        guard case .web(let url) = item.kind else { return nil }
        return cachedFavicon(for: url)
    }

    static func defaultWebIcon() -> NSImage {
        NSImage(
            systemSymbolName: "globe",
            accessibilityDescription: nil
        ) ?? NSImage(size: NSSize(width: 32, height: 32))
    }

    private static var applicationSupportDirectory: URL {
        FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first ?? FileManager.default.homeDirectoryForCurrentUser
    }

    private static func createDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(
            at: url,
            withIntermediateDirectories: true
        )
    }

    private static func isValid(_ image: NSImage) -> Bool {
        image.isValid && image.size.width > 0 && image.size.height > 0
    }
}

private enum LauncherIconStoreError: Error {
    case invalidHost
    case invalidImage
}
