import Foundation
import CryptoKit

struct LiveWallpaperCatalogueDocument: Decodable {
    let manifestID: String
    let manifestVersion: String
    let schemaVersion: Int
    let sourcePolicy: String
    let items: [LiveWallpaperEntry]

    static func load(from bundle: Bundle = .main) -> LiveWallpaperCatalogueDocument? {
        guard let url = bundle.url(forResource: "live-wallpapers", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return nil }
        return decode(data)
    }

    static func decode(_ data: Data) -> LiveWallpaperCatalogueDocument? {
        guard let document = try? JSONDecoder().decode(Self.self, from: data),
              document.schemaVersion == 2,
              document.manifestID == "studio.first-party.wallpapers",
              Self.isSemanticVersion(document.manifestVersion),
              document.items.count >= 10,
              Set(document.items.map(\.id)).count == document.items.count,
              document.items.allSatisfy(\.isSafeSource) else { return nil }
        return document
    }

    private static func isSemanticVersion(_ value: String) -> Bool {
        value.range(of: "^[0-9]+\\.[0-9]+\\.[0-9]+$", options: .regularExpression) != nil
    }
}

struct LiveWallpaperEntry: Decodable, Identifiable, Sendable {
    struct Resolution: Decodable, Sendable { let width: Int; let height: Int }
    struct Compatibility: Decodable, Sendable {
        let minimumMacOSVersion: String
        let container: String
        let playbackAPI: String
    }

    let id: String
    let version: String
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
    let resolution: Resolution
    let duration: Double?
    let frameRate: Double?
    let codec: String
    let estimatedFileSize: Int64
    let sha256: String?
    let posterURL: URL?
    let mediaStatus: String
    let audioStatus: String
    let mediaType: String
    let compatibility: Compatibility
    let publicationState: String

    var isSafeSource: Bool {
        let validID = id.range(of: "^[a-z0-9]+(?:-[a-z0-9]+)*$", options: .regularExpression) != nil
        let validVersion = version.range(of: "^[0-9]+\\.[0-9]+\\.[0-9]+$", options: .regularExpression) != nil
        let allowedPageHosts: Set<String> = ["svs.gsfc.nasa.gov", "images.nasa.gov", "oceanexplorer.noaa.gov"]
        let allowedMediaHosts: Set<String> = ["svs.gsfc.nasa.gov", "images-assets.nasa.gov", "oceanexplorer.noaa.gov"]
        return validID && validVersion && mediaType == "video" && publicationState == "catalogue-only" &&
            compatibility.minimumMacOSVersion == "14.0" && compatibility.container == "mp4" && compatibility.playbackAPI == "AVFoundation" &&
            estimatedFileSize > 0 && estimatedFileSize <= LiveWallpaperTransferPolicy.maximumBytes &&
            resolution.width > 0 && resolution.height > 0 && (duration.map { $0.isFinite && $0 > 0 } ?? true) &&
            (frameRate.map { $0.isFinite && $0 > 0 } ?? true) &&
            sourcePageURL.scheme == "https" && directMediaURL.scheme == "https" && licenseURL.scheme == "https" &&
            allowedPageHosts.contains(sourcePageURL.host ?? "") && allowedMediaHosts.contains(directMediaURL.host ?? "") &&
            directMediaURL.pathExtension.lowercased() == compatibility.container &&
            (posterURL == nil || (posterURL?.scheme == "https" && ["svs.gsfc.nasa.gov", "images.nasa.gov", "oceanexplorer.noaa.gov", "images-assets.nasa.gov"].contains(posterURL?.host ?? ""))) &&
            (sha256.map { $0.count == 64 && $0.allSatisfy(\.isHexDigit) } ?? false)
    }

    var attributionRecord: WallpaperAttribution {
        WallpaperAttribution(sourceName: sourceName, sourcePageURL: sourcePageURL, creatorName: creator, licenseName: licenseName, licenseURL: licenseURL, attribution: attribution, contentID: id)
    }

    var estimatedSizeLabel: String { ByteCountFormatter.string(fromByteCount: estimatedFileSize, countStyle: .file) }
}

enum LiveWallpaperDownloadError: LocalizedError {
    case untrustedSource
    case invalidResponse
    case tooLarge
    case checksumMismatch

    var errorDescription: String? {
        switch self {
        case .untrustedSource: "This video source is not in Studio’s approved catalogue."
        case .invalidResponse: "The source did not return a supported MP4 video."
        case .tooLarge: "This video is larger than Studio’s 200 MB per-file safety limit."
        case .checksumMismatch: "The downloaded video doesn’t match the catalogue’s verified checksum."
        }
    }
}

enum LiveWallpaperTransferPolicy {
    static let maximumBytes: Int64 = 200 * 1_024 * 1_024

    static func allows(size: Int64) -> Bool {
        size > 0 && size <= maximumBytes
    }

    static func checksumMatches(expected: String?, actual: String) -> Bool {
        guard let expected else { return true }
        return expected.caseInsensitiveCompare(actual) == .orderedSame
    }
}

private struct LiveDownloadResult: @unchecked Sendable {
    let url: URL
    let response: URLResponse
}

private final class DownloadProgressDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    private let receiveProgress: @Sendable (Double) -> Void
    private let maximumBytes: Int64
    private let lock = NSLock()
    private var continuation: CheckedContinuation<LiveDownloadResult, Error>?
    private var task: URLSessionDownloadTask?
    private var completed = false
    private var exceededSizeLimit = false
    private var session: URLSession!

    init(maximumBytes: Int64, receiveProgress: @escaping @Sendable (Double) -> Void) {
        self.maximumBytes = maximumBytes
        self.receiveProgress = receiveProgress
        super.init()
        session = URLSession(configuration: .ephemeral, delegate: self, delegateQueue: nil)
    }

    func run(request: URLRequest) async throws -> LiveDownloadResult {
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.lock()
                self.continuation = continuation
                let downloadTask = session.downloadTask(with: request)
                task = downloadTask
                let wasCancelled = Task.isCancelled
                lock.unlock()
                if wasCancelled { downloadTask.cancel(); return }
                downloadTask.resume()
            }
        } onCancel: {
            self.cancel()
        }
    }

    func cancel() {
        lock.lock()
        let task = task
        lock.unlock()
        task?.cancel()
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64, totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        if totalBytesWritten > maximumBytes {
            lock.lock()
            exceededSizeLimit = true
            lock.unlock()
            downloadTask.cancel()
            return
        }
        guard totalBytesExpectedToWrite > 0 else { return }
        receiveProgress(min(max(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite), 0), 1))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        lock.lock()
        let exceeded = exceededSizeLimit
        lock.unlock()
        guard !exceeded else {
            finish(.failure(LiveWallpaperDownloadError.tooLarge))
            return
        }
        let durable = FileManager.default.temporaryDirectory.appendingPathComponent("studio-live-transfer-\(UUID().uuidString).mp4")
        do {
            try FileManager.default.copyItem(at: location, to: durable)
            guard let response = downloadTask.response else { throw LiveWallpaperDownloadError.invalidResponse }
            finish(.success(LiveDownloadResult(url: durable, response: response)))
        } catch {
            try? FileManager.default.removeItem(at: durable)
            finish(.failure(error))
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let error else { return }
        lock.lock()
        let exceeded = exceededSizeLimit
        lock.unlock()
        finish(.failure(exceeded ? LiveWallpaperDownloadError.tooLarge : error))
    }

    private func finish(_ result: Result<LiveDownloadResult, Error>) {
        lock.lock()
        guard !completed else { lock.unlock(); return }
        completed = true
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(with: result)
        session.finishTasksAndInvalidate()
    }
}

enum LiveWallpaperDownloader {
    static func download(_ entry: LiveWallpaperEntry, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        guard entry.isSafeSource else { throw LiveWallpaperDownloadError.untrustedSource }
        var request = URLRequest(url: entry.directMediaURL)
        request.timeoutInterval = 240
        request.setValue("Studio macOS live wallpaper catalogue", forHTTPHeaderField: "User-Agent")
        let delegate = DownloadProgressDelegate(maximumBytes: LiveWallpaperTransferPolicy.maximumBytes, receiveProgress: progress)
        let result = try await delegate.run(request: request)
        let temporary = result.url
        defer { try? FileManager.default.removeItem(at: temporary) }
        let response = result.response
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let host = http.url?.host, host == entry.directMediaURL.host,
              let mime = http.mimeType?.lowercased(), ["video/mp4", "application/mp4"].contains(mime) else {
            try? FileManager.default.removeItem(at: temporary)
            throw LiveWallpaperDownloadError.invalidResponse
        }
        let attributes = try FileManager.default.attributesOfItem(atPath: temporary.path)
        guard let bytes = attributes[.size] as? NSNumber, bytes.int64Value > 0 else { try? FileManager.default.removeItem(at: temporary); throw LiveWallpaperDownloadError.invalidResponse }
        guard LiveWallpaperTransferPolicy.allows(size: bytes.int64Value) else { try? FileManager.default.removeItem(at: temporary); throw LiveWallpaperDownloadError.tooLarge }
        if let expectedHash = entry.sha256 {
            let actualHash = try await sha256(for: temporary)
            guard LiveWallpaperTransferPolicy.checksumMatches(expected: expectedHash, actual: actualHash) else {
                try? FileManager.default.removeItem(at: temporary)
                throw LiveWallpaperDownloadError.checksumMismatch
            }
        }
        let managedTemporary = FileManager.default.temporaryDirectory.appendingPathComponent("studio-live-\(UUID().uuidString).mp4")
        try FileManager.default.moveItem(at: temporary, to: managedTemporary)
        return managedTemporary
    }

    private static func sha256(for url: URL) async throws -> String {
        try await Task.detached(priority: .utility) {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var digest = SHA256()
            while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty { digest.update(data: chunk) }
            return digest.finalize().map { String(format: "%02x", $0) }.joined()
        }.value
    }
}
