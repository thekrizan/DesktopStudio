import Foundation

struct StarterCatalogueDocument: Decodable {
    let schemaVersion: Int
    let source: String
    let sourcePolicy: String
    let items: [StarterWallpaper]
}

struct StarterWallpaper: Decodable, Identifiable, Sendable {
    struct Resolution: Decodable, Sendable {
        let width: Int
        let height: Int
    }

    let id: String
    let title: String
    let description: String
    let category: String
    let tags: [String]
    let creator: String
    let sourceName: String
    let sourcePageURL: URL
    let directMediaURL: URL
    let licenseName: String
    let licenseURL: URL
    let attribution: String
    let mediaType: String
    let resolution: Resolution
    let aspectRatio: String
    let duration: Double?
    let frameRate: Double?
    let codec: String
    let fileSize: Int64?
    let sha256: String?
    let posterURL: URL
    let downloadStatus: String

    var attributionRecord: WallpaperAttribution {
        WallpaperAttribution(sourceName: sourceName, sourcePageURL: sourcePageURL, creatorName: creator, licenseName: licenseName, licenseURL: licenseURL, attribution: attribution)
    }

    var sizeLabel: String {
        guard let fileSize else { return "Size provided by source" }
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter.string(fromByteCount: fileSize)
    }

    var isRedistributableLicense: Bool {
        licenseName.hasPrefix("CC0") || licenseName.hasPrefix("CC BY") || licenseName.hasPrefix("Public domain")
    }
}

enum StarterCatalogue {
    static func load(from bundle: Bundle = .main) -> StarterCatalogueDocument? {
        guard let url = bundle.url(forResource: "starter-wallpapers", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return decode(data)
    }

    static func decode(_ data: Data) -> StarterCatalogueDocument? {
        guard let document = try? JSONDecoder().decode(StarterCatalogueDocument.self, from: data),
              document.schemaVersion == 1,
              document.items.count >= 12,
              document.items.allSatisfy({
                  $0.sourcePageURL.host == "commons.wikimedia.org" &&
                  $0.directMediaURL.host == "commons.wikimedia.org" &&
                  $0.posterURL.host == "commons.wikimedia.org" &&
                  $0.licenseURL.scheme == "https" && $0.isRedistributableLicense && $0.mediaType == "Still"
              }) else { return nil }
        return document
    }
}

enum CatalogueDownloadError: LocalizedError {
    case invalidSource
    case invalidResponse
    case tooLarge

    var errorDescription: String? {
        switch self {
        case .invalidSource: "This catalogue entry does not have a permitted source URL."
        case .invalidResponse: "The source did not return a readable image file."
        case .tooLarge: "The image is larger than Studio’s 120 MB import limit."
        }
    }
}

enum CatalogueDownloader {
    static func download(_ item: StarterWallpaper) async throws -> URL {
        guard item.isRedistributableLicense,
              item.directMediaURL.scheme == "https",
              item.directMediaURL.host == "commons.wikimedia.org" else { throw CatalogueDownloadError.invalidSource }
        var request = URLRequest(url: item.directMediaURL)
        request.timeoutInterval = 90
        request.setValue("Studio macOS wallpaper catalogue", forHTTPHeaderField: "User-Agent")
        let (downloaded, response) = try await URLSession.shared.download(for: request)
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode),
              let mime = response.mimeType?.lowercased(), mime.hasPrefix("image/") else { throw CatalogueDownloadError.invalidResponse }
        let attributes = try FileManager.default.attributesOfItem(atPath: downloaded.path)
        guard let bytes = attributes[.size] as? NSNumber, bytes.int64Value <= 120 * 1_024 * 1_024 else { throw CatalogueDownloadError.tooLarge }
        let ext = item.directMediaURL.pathExtension.lowercased()
        guard ["jpg", "jpeg", "png", "tif", "tiff", "heic"].contains(ext) else { throw CatalogueDownloadError.invalidResponse }
        let durableTemporary = FileManager.default.temporaryDirectory.appendingPathComponent("studio-catalogue-\(UUID().uuidString).\(ext)")
        try FileManager.default.moveItem(at: downloaded, to: durableTemporary)
        return durableTemporary
    }
}
