import Foundation

/// Version string from the running bundle's Info.plist.
enum AppVersion {
    static var short: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    static var build: String? {
        guard let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              !build.isEmpty else {
            return nil
        }
        return build
    }

    /// "1.0.0 (1)" when a build number exists, otherwise "1.0.0".
    static var displayString: String {
        if let build {
            return "\(short) (\(build))"
        }
        return short
    }
}

/// Dotted numeric version ("1.2.10", "v1.2", "1.2.0-beta" -> [1, 2, 0]).
struct VersionNumber: Comparable, Equatable {
    let components: [Int]

    init?(_ raw: String) {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.first == "v" || text.first == "V" {
            text.removeFirst()
        }
        let prefix = text.prefix { $0.isNumber || $0 == "." }
        let parts = prefix.split(separator: ".", omittingEmptySubsequences: true)
        let numbers = parts.compactMap { Int($0) }
        guard !parts.isEmpty, numbers.count == parts.count else { return nil }
        components = numbers
    }

    static func < (lhs: VersionNumber, rhs: VersionNumber) -> Bool {
        let count = max(lhs.components.count, rhs.components.count)
        for index in 0..<count {
            let left = index < lhs.components.count ? lhs.components[index] : 0
            let right = index < rhs.components.count ? rhs.components[index] : 0
            if left != right {
                return left < right
            }
        }
        return false
    }
}

enum UpdateCheckResult: Equatable {
    case upToDate
    case updateAvailable(version: String, releasePageURL: URL?)
    /// GitHub answered 404 — typically a private repository without credentials.
    case unavailable
    case failed(String)
}

enum UpdateChecker {
    static let repositoryURL = URL(string: "https://github.com/Slade-2/StatsBar")!
    static let releasesPageURL = URL(string: "https://github.com/Slade-2/StatsBar/releases")!

    private static let latestReleaseURL = URL(
        string: "https://api.github.com/repos/Slade-2/StatsBar/releases/latest"
    )!

    /// No embedded token: unauthenticated requests. A private repository
    /// answers 404, which is reported as `.unavailable` with a repository
    /// fallback link instead of an error.
    static func checkLatestRelease(currentVersion: String) async -> UpdateCheckResult {
        var request = URLRequest(url: latestReleaseURL)
        request.timeoutInterval = 10
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("StatsBar", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else {
                return .failed("响应无效")
            }
            if http.statusCode == 404 {
                return .unavailable
            }
            guard http.statusCode == 200 else {
                return .failed("服务器返回 HTTP \(http.statusCode)")
            }
            guard let release = try? JSONDecoder().decode(GitHubRelease.self, from: data) else {
                return .failed("无法解析版本信息")
            }
            guard let latest = VersionNumber(release.tagName) else {
                return .failed("无法解析版本号 \(release.tagName)")
            }
            guard let current = VersionNumber(currentVersion) else {
                return .failed("当前版本号无效")
            }
            if latest > current {
                return .updateAvailable(
                    version: release.tagName,
                    releasePageURL: release.htmlURL
                )
            }
            return .upToDate
        } catch let error as URLError {
            switch error.code {
            case .timedOut:
                return .failed("请求超时")
            case .notConnectedToInternet:
                return .failed("无网络连接")
            case .cannotFindHost, .cannotConnectToHost:
                return .failed("无法连接服务器")
            default:
                return .failed(error.localizedDescription)
            }
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}

private struct GitHubRelease: Decodable {
    let tagName: String
    let htmlURL: URL?

    private enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case htmlURL = "html_url"
    }
}
