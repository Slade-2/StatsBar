import Combine
import Darwin
import Foundation

@MainActor
final class PublicIPStore: ObservableObject {
    static let shared = PublicIPStore()

    @Published private(set) var ipv4: String?
    @Published private(set) var ipv6: String?
    @Published private(set) var failed = false

    private var visibleCards: Set<UUID> = []
    private var requestTask: Task<Void, Never>?
    private var requestID = UUID()
    private var lastSuccess: Date?
    private var networkAvailable = true

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 3
        configuration.timeoutIntervalForResource = 3
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: configuration)
    }()

    private init() {}

    func show(_ id: UUID) {
        visibleCards.insert(id)
        refresh()
    }

    func hide(_ id: UUID) {
        visibleCards.remove(id)
        if visibleCards.isEmpty {
            requestTask?.cancel()
            requestTask = nil
            requestID = UUID()
        }
    }

    func setNetworkAvailable(_ available: Bool) {
        guard networkAvailable != available else { return }
        networkAvailable = available
        if available {
            refresh()
        } else {
            requestTask?.cancel()
            requestTask = nil
            requestID = UUID()
            ipv4 = nil
            ipv6 = nil
            lastSuccess = nil
            failed = true
        }
    }

    func refresh(force: Bool = false) {
        guard !visibleCards.isEmpty, requestTask == nil else { return }
        guard force || networkAvailable else { return }
        if !force, let lastSuccess, Date().timeIntervalSince(lastSuccess) < 300 { return }

        let id = UUID()
        requestID = id
        failed = false
        requestTask = Task {
            async let v4 = Self.fetch("https://api.ipify.org", family: AF_INET)
            async let v6 = Self.fetch("https://api6.ipify.org", family: AF_INET6)
            let nextIPv4 = try? await v4
            let nextIPv6 = try? await v6
            guard !Task.isCancelled, requestID == id, !visibleCards.isEmpty else { return }
            ipv4 = nextIPv4
            ipv6 = nextIPv6
            failed = nextIPv4 == nil
            lastSuccess = nextIPv4 == nil ? nil : Date()
            requestTask = nil
        }
    }

    private static func fetch(_ urlString: String, family: Int32) async throws -> String {
        let request = URLRequest(url: URL(string: urlString)!, timeoutInterval: 3)
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse,
              response.statusCode == 200,
              let value = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        else { throw URLError(.badServerResponse) }

        let isValid = value.withCString { pointer -> Bool in
            if family == AF_INET {
                var address = in_addr()
                return inet_pton(family, pointer, &address) == 1
            }
            var address = in6_addr()
            return inet_pton(family, pointer, &address) == 1
        }
        guard isValid else { throw URLError(.cannotParseResponse) }
        return value
    }
}
