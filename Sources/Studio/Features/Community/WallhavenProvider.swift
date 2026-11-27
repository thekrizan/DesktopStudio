import Foundation

enum WallhavenCategory: String, CaseIterable, Identifiable, Sendable {
    case general = "General"
    case anime = "Anime & Illustration"
    var id: String { rawValue }
    var apiValue: String { self == .general ? "100" : "010" }
}

struct CommunityWallpaper: Decodable, Identifiable, Sendable {
    struct Thumbnails: Decodable, Sendable {
        let large: URL
        let original: URL
        let small: URL
    }

    let id: String
    let url: URL
    let resolution: String
    let ratio: String
    let category: String
    let purity: String
    let path: URL
    let thumbs: Thumbnails
    let source: String?

    var width: Int? {
        Int(resolution.split(separator: "x").first ?? "")
    }
}

struct WallhavenPage: Decodable, Sendable {
    struct Meta: Decodable, Sendable {
        let currentPage: Int
        let lastPage: Int
        enum CodingKeys: String, CodingKey {
            case currentPage = "current_page"
            case lastPage = "last_page"
        }
    }
    let data: [CommunityWallpaper]
    let meta: Meta
}

struct WallhavenWallpaperDetails: Decodable, Sendable {
    struct Envelope: Decodable, Sendable {
        struct Uploader: Decodable, Sendable { let username: String }
        struct Tag: Decodable, Sendable { let name: String }
        let uploader: Uploader?
        let source: String?
        let tags: [Tag]?
    }
    let data: Envelope
}

enum CommunityProviderError: LocalizedError {
    case invalidResponse
    case rateLimited
    case serviceUnavailable

    var errorDescription: String? {
        switch self {
        case .invalidResponse: "Wallhaven returned an unexpected response. Try again."
        case .rateLimited: "Wallhaven is receiving too many requests. Wait a moment and try again."
        case .serviceUnavailable: "Wallhaven could not complete this search. Check your connection and retry."
        }
    }
}

actor WallhavenProvider {
    private struct CachedPage {
        let value: WallhavenPage
        let savedAt: Date
    }
    private var cache: [String: CachedPage] = [:]
    private var lastRequestAt = Date.distantPast
    private let cacheLifetime: TimeInterval = 180

    func search(query: String, category: WallhavenCategory, page: Int = 1) async throws -> WallhavenPage {
        let normalized = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = "\(category.apiValue)|\(normalized.lowercased())|\(page)"
        if let entry = cache[key], Date().timeIntervalSince(entry.savedAt) < cacheLifetime { return entry.value }

        guard let endpoint = URL(string: "https://wallhaven.cc/api/v1/search") else { throw CommunityProviderError.invalidResponse }
        var components = URLComponents(url: endpoint, resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "categories", value: category.apiValue),
            URLQueryItem(name: "purity", value: "100"),
            URLQueryItem(name: "page", value: String(max(1, page))),
            URLQueryItem(name: "sorting", value: "relevance")
        ]
        if !normalized.isEmpty { components?.queryItems?.append(URLQueryItem(name: "q", value: normalized)) }
        guard let url = components?.url else { throw CommunityProviderError.invalidResponse }

        let spacing = 1.4 - Date().timeIntervalSince(lastRequestAt)
        if spacing > 0 { try await Task.sleep(for: .seconds(spacing)) }
        try Task.checkCancellation()

        var request = URLRequest(url: url)
        request.timeoutInterval = 18
        request.setValue("Studio macOS wallpaper discovery", forHTTPHeaderField: "User-Agent")
        lastRequestAt = Date()
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw CommunityProviderError.invalidResponse }
        guard response.statusCode != 429 else { throw CommunityProviderError.rateLimited }
        guard (200..<300).contains(response.statusCode) else { throw CommunityProviderError.serviceUnavailable }
        let decoded = try JSONDecoder().decode(WallhavenPage.self, from: data)
        let safeResults = decoded.data.filter { $0.purity == "sfw" && $0.path.scheme == "https" && $0.url.host == "wallhaven.cc" }
        let result = WallhavenPage(data: safeResults, meta: decoded.meta)
        cache[key] = CachedPage(value: result, savedAt: .now)
        return result
    }

    func details(for id: String) async throws -> WallhavenWallpaperDetails {
        guard id.range(of: "^[a-zA-Z0-9]{6}$", options: .regularExpression) != nil,
              let url = URL(string: "https://wallhaven.cc/api/v1/w/\(id)") else { throw CommunityProviderError.invalidResponse }
        let spacing = 1.4 - Date().timeIntervalSince(lastRequestAt)
        if spacing > 0 { try await Task.sleep(for: .seconds(spacing)) }
        try Task.checkCancellation()
        var request = URLRequest(url: url)
        request.timeoutInterval = 18
        request.setValue("Studio macOS wallpaper discovery", forHTTPHeaderField: "User-Agent")
        lastRequestAt = Date()
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw CommunityProviderError.invalidResponse }
        guard response.statusCode != 429 else { throw CommunityProviderError.rateLimited }
        guard (200..<300).contains(response.statusCode) else { throw CommunityProviderError.serviceUnavailable }
        return try JSONDecoder().decode(WallhavenWallpaperDetails.self, from: data)
    }
}
