import AppKit
import Foundation
import ImageIO

actor FaviconService {
    static let shared = FaviconService()

    /// Both the declared and the actually received body are capped: the site
    /// URL is user controlled, so a hostile response must not be able to
    /// balloon memory before it is discarded.
    private static let maximumResponseBytes = 2 * 1024 * 1024
    /// Decoded bitmaps above these bounds are dropped before decoding.
    private static let maximumPixelDimension = 4_096
    private static let maximumPixelCount = 16_777_216

    private static let userAgent = [
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7)",
        "AppleWebKit/537.36 (KHTML, like Gecko)",
        "Chrome/126.0.0.0 Safari/537.36"
    ].joined(separator: " ")

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 10
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    private var inFlight: [String: Task<Bool, Never>] = [:]

    @discardableResult
    func fetchIfNeeded(for siteURL: URL) async -> Bool {
        guard let cacheURL = LauncherIconStore.faviconCacheURL(for: siteURL) else {
            return false
        }
        if FileManager.default.fileExists(atPath: cacheURL.path),
           LauncherIconStore.cachedFavicon(for: siteURL) != nil {
            return true
        }

        let key = cacheURL.path
        if let task = inFlight[key] {
            return await task.value
        }

        let task = Task.detached(priority: .utility) {
            await Self.downloadAndCacheFavicon(for: siteURL)
        }
        inFlight[key] = task
        let success = await task.value
        inFlight[key] = nil
        return success
    }

    nonisolated static func preferredIconURLs(
        inHTML html: String,
        pageURL: URL
    ) -> [URL] {
        let candidates = linkIconCandidates(inHTML: html, pageURL: pageURL)
            .sorted {
                if $0.priority != $1.priority {
                    return $0.priority < $1.priority
                }
                if $0.pixelCount != $1.pixelCount {
                    return $0.pixelCount > $1.pixelCount
                }
                return $0.order < $1.order
            }

        var seen = Set<String>()
        var result: [URL] = []
        for candidate in candidates where seen.insert(candidate.url.absoluteString).inserted {
            result.append(candidate.url)
        }
        if let fallbackURL = fallbackIconURL(for: pageURL),
           seen.insert(fallbackURL.absoluteString).inserted {
            result.append(fallbackURL)
        }
        return result
    }

    private nonisolated static func downloadAndCacheFavicon(for siteURL: URL) async -> Bool {
        let candidates: [URL]
        if let html = await fetchPageHTML(for: siteURL) {
            candidates = preferredIconURLs(inHTML: html, pageURL: siteURL)
        } else if let fallbackURL = fallbackIconURL(for: siteURL) {
            candidates = [fallbackURL]
        } else {
            candidates = []
        }

        for candidate in candidates {
            guard !Task.isCancelled else { return false }
            guard let data = await fetchData(from: candidate),
                  let pngData = pngData(from: data) else {
                continue
            }
            do {
                try LauncherIconStore.saveFaviconPNGData(pngData, for: siteURL)
                return true
            } catch {
                continue
            }
        }
        return false
    }

    private nonisolated static func fetchPageHTML(for siteURL: URL) async -> String? {
        guard let data = await fetchData(from: siteURL) else { return nil }
        return decodeHTML(data)
    }

    private nonisolated static func fetchData(from url: URL) async -> Data? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(
            "text/html,application/xhtml+xml,image/avif,image/webp,image/*,*/*;q=0.8",
            forHTTPHeaderField: "Accept"
        )

        guard let (stream, response) = try? await session.bytes(for: request),
              let httpResponse = response as? HTTPURLResponse,
              (200..<300).contains(httpResponse.statusCode) else {
            return nil
        }

        // Content-Length is only a hint (it can be missing or wrong), the
        // streamed read below enforces the same limit on the real body.
        if httpResponse.expectedContentLength > Int64(maximumResponseBytes) {
            return nil
        }

        var body = Data()
        body.reserveCapacity(64 * 1024)
        do {
            for try await byte in stream {
                body.append(byte)
                if body.count > maximumResponseBytes {
                    return nil
                }
            }
        } catch {
            return nil
        }
        return body
    }

    private nonisolated static func decodeHTML(_ data: Data) -> String? {
        if let decoded = String(data: data, encoding: .utf8) {
            return decoded
        }
        if let decoded = String(data: data, encoding: .isoLatin1) {
            return decoded
        }
        return String(data: data, encoding: .windowsCP1252)
    }

    private nonisolated static func fallbackIconURL(for siteURL: URL) -> URL? {
        guard let scheme = siteURL.scheme,
              let host = siteURL.host,
              !host.isEmpty else {
            return nil
        }

        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        components.port = siteURL.port
        components.path = "/favicon.ico"
        return components.url
    }

    private nonisolated static func linkIconCandidates(
        inHTML html: String,
        pageURL: URL
    ) -> [IconCandidate] {
        guard let linkExpression = try? NSRegularExpression(
            pattern: "<link\\b[^>]*>",
            options: [.caseInsensitive, .dotMatchesLineSeparators]
        ) else {
            return []
        }

        let fullRange = NSRange(html.startIndex..<html.endIndex, in: html)
        return linkExpression.matches(in: html, range: fullRange).enumerated().compactMap {
            order,
            match in
            guard let tagRange = Range(match.range, in: html) else { return nil }
            let attributes = attributes(in: String(html[tagRange]))
            guard let rel = attributes["rel"]?.lowercased(),
                  let rawHref = attributes["href"] else {
                return nil
            }

            let relTokens = Set(rel.split(whereSeparator: \.isWhitespace).map(String.init))
            let isAppleTouchIcon = relTokens.contains("apple-touch-icon")
                || relTokens.contains("apple-touch-icon-precomposed")
            let isIcon = relTokens.contains("icon")
            guard isAppleTouchIcon || isIcon,
                  let iconURL = resolvedURL(rawHref, relativeTo: pageURL) else {
                return nil
            }

            if !isAppleTouchIcon {
                let type = attributes["type"]?.lowercased() ?? ""
                if type.contains("svg") || iconURL.pathExtension.lowercased() == "svg" {
                    return nil
                }
            }

            return IconCandidate(
                url: iconURL,
                priority: isAppleTouchIcon ? 0 : 1,
                pixelCount: pixelCount(from: attributes["sizes"]),
                order: order
            )
        }
    }

    private nonisolated static func attributes(in tag: String) -> [String: String] {
        guard let expression = try? NSRegularExpression(
            pattern: #"([A-Za-z_:][-A-Za-z0-9_:.]*)\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+))"#
        ) else {
            return [:]
        }

        let fullRange = NSRange(tag.startIndex..<tag.endIndex, in: tag)
        var result: [String: String] = [:]
        for match in expression.matches(in: tag, range: fullRange) {
            guard let nameRange = Range(match.range(at: 1), in: tag) else { continue }
            let valueRange = (2...4)
                .map { match.range(at: $0) }
                .first { $0.location != NSNotFound }
            guard let valueRange,
                  let range = Range(valueRange, in: tag) else {
                continue
            }
            let value = String(tag[range])
                .replacingOccurrences(of: "&amp;", with: "&")
            result[String(tag[nameRange]).lowercased()] = value
        }
        return result
    }

    private nonisolated static func resolvedURL(
        _ rawValue: String,
        relativeTo pageURL: URL
    ) -> URL? {
        guard let url = URL(string: rawValue, relativeTo: pageURL)?.absoluteURL,
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https" else {
            return nil
        }
        return url
    }

    private nonisolated static func pixelCount(from sizes: String?) -> Int {
        guard let sizes else { return 0 }
        var maximum = 0
        for size in sizes.split(whereSeparator: \.isWhitespace) {
            let dimensions = size.lowercased().split(separator: "x")
            guard dimensions.count == 2,
                  let width = Int(dimensions[0]),
                  let height = Int(dimensions[1]) else {
                continue
            }
            maximum = max(maximum, width * height)
        }
        return maximum
    }

    private nonisolated static func pngData(from data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(
                  source,
                  0,
                  nil
              ) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0,
              height > 0,
              width <= maximumPixelDimension,
              height <= maximumPixelDimension,
              width * height <= maximumPixelCount,
              let image = NSImage(data: data),
              image.isValid,
              image.size.width > 0,
              image.size.height > 0,
              let tiffData = image.tiffRepresentation,
              let bitmap = NSBitmapImageRep(data: tiffData),
              let pngData = bitmap.representation(using: .png, properties: [:]) else {
            return nil
        }
        return pngData
    }
}

private struct IconCandidate {
    let url: URL
    let priority: Int
    let pixelCount: Int
    let order: Int
}
