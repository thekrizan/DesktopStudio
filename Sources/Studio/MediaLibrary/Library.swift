import AppKit
import AVFoundation
import Combine
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers
import OSLog

@MainActor
final class Library: ObservableObject {
    @Published private(set) var items: [Wallpaper] = []
    @Published private(set) var collections: [WallpaperCollection] = []
    @Published var selectedID: UUID?
    @Published private(set) var activeID: UUID?
    @Published private(set) var wantsPlayback = true
    @Published var importError: String?

    let root: URL
    private let indexURL: URL
    private let fileManager = FileManager.default
    private let logger = Logger(subsystem: "com.studio.desktop", category: "persistence")
    private let importLogger = Logger(subsystem: "com.studio.desktop", category: "media-import")
    private let videoExtensions: Set<String> = ["mp4", "mov", "m4v"]
    private let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "tif", "tiff", "gif"]

    init(root: URL? = nil) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.root = root ?? support.appendingPathComponent("Studio/Media", isDirectory: true)
        indexURL = self.root.deletingLastPathComponent().appendingPathComponent("library.json")
        do {
            try fileManager.createDirectory(at: self.root, withIntermediateDirectories: true)
            recoverInterruptedImports()
            load()
        } catch {
            let failure = error as NSError
            logger.error("Library startup failed (\(failure.domain, privacy: .public), \(failure.code, privacy: .public))")
        }
    }

    func file(for item: Wallpaper) -> URL { root.appendingPathComponent(item.filename) }
    func poster(for item: Wallpaper) -> URL? { item.posterFilename.map { root.appendingPathComponent($0) } }

    func setActive(_ id: UUID?) throws {
        guard id == nil || items.contains(where: { $0.id == id }) else { return }
        let old = activeID
        let oldSelection = selectedID
        activeID = id
        selectedID = id ?? selectedID
        do { try persist() } catch { activeID = old; selectedID = oldSelection; throw error }
    }

    func setWantsPlayback(_ value: Bool) throws {
        let old = wantsPlayback
        wantsPlayback = value
        do { try persist() } catch { wantsPlayback = old; throw error }
    }

    func toggleFavorite(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let previous = items[index].isFavorite
        items[index].isFavorite.toggle()
        do { try persist() }
        catch {
            items[index].isFavorite = previous
            importError = "Studio couldn’t save this favourite. Your library is unchanged."
            let failure = error as NSError
            logger.error("Could not persist favourite state (\(failure.domain, privacy: .public), \(failure.code, privacy: .public))")
        }
        WidgetSharedData.publishFavorite(from: items, libraryRoot: root)
    }

    func setCategory(_ category: String, for id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let previous = items[index].category
        items[index].category = category
        do { try persist() }
        catch {
            items[index].category = previous
            importError = "Studio couldn’t save this category. Your library is unchanged."
            let failure = error as NSError
            logger.error("Could not persist wallpaper category (\(failure.domain, privacy: .public), \(failure.code, privacy: .public))")
        }
    }

    @discardableResult
    func createCollection(named rawName: String) throws -> WallpaperCollection? {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw CollectionError.emptyName }
        guard !collections.contains(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else { throw CollectionError.duplicateName }
        let collection = WallpaperCollection(id: UUID(), name: name, wallpaperIDs: [], createdAt: .now)
        collections.insert(collection, at: 0)
        do { try persist(); return collection }
        catch { collections.removeAll { $0.id == collection.id }; throw error }
    }

    func renameCollection(_ id: UUID, to rawName: String) throws {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw CollectionError.emptyName }
        guard let index = collections.firstIndex(where: { $0.id == id }) else { return }
        guard !collections.contains(where: { $0.id != id && $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else { throw CollectionError.duplicateName }
        let previous = collections[index].name
        collections[index].name = name
        do { try persist() } catch { collections[index].name = previous; throw error }
    }

    func deleteCollection(_ id: UUID) throws {
        guard let index = collections.firstIndex(where: { $0.id == id }) else { return }
        let removed = collections.remove(at: index)
        do { try persist() } catch { collections.insert(removed, at: min(index, collections.count)); throw error }
    }

    func add(_ wallpaperID: UUID, to collectionID: UUID) throws {
        guard items.contains(where: { $0.id == wallpaperID }), let index = collections.firstIndex(where: { $0.id == collectionID }), !collections[index].wallpaperIDs.contains(wallpaperID) else { return }
        collections[index].wallpaperIDs.append(wallpaperID)
        do { try persist() } catch { collections[index].wallpaperIDs.removeAll { $0 == wallpaperID }; throw error }
    }

    func remove(_ wallpaperID: UUID, from collectionID: UUID) throws {
        guard let index = collections.firstIndex(where: { $0.id == collectionID }), let itemIndex = collections[index].wallpaperIDs.firstIndex(of: wallpaperID) else { return }
        collections[index].wallpaperIDs.remove(at: itemIndex)
        do { try persist() } catch { collections[index].wallpaperIDs.insert(wallpaperID, at: itemIndex); throw error }
    }

    func moveWallpaper(in collectionID: UUID, from source: Int, to destination: Int) throws {
        guard let index = collections.firstIndex(where: { $0.id == collectionID }),
              collections[index].wallpaperIDs.indices.contains(source), collections[index].wallpaperIDs.indices.contains(destination), source != destination else { return }
        let oldOrder = collections[index].wallpaperIDs
        let value = collections[index].wallpaperIDs.remove(at: source)
        collections[index].wallpaperIDs.insert(value, at: destination)
        do { try persist() } catch { collections[index].wallpaperIDs = oldOrder; throw error }
    }

    func wallpapers(in collection: WallpaperCollection) -> [Wallpaper] {
        let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        return collection.wallpaperIDs.compactMap { byID[$0] }
    }

    func shuffle(in collection: WallpaperCollection, excluding id: UUID? = nil) -> Wallpaper? {
        let candidates = wallpapers(in: collection).filter { $0.id != id }
        return candidates.randomElement() ?? wallpapers(in: collection).first
    }

    func step(from id: UUID?, offset: Int) -> Wallpaper? {
        guard !items.isEmpty else { return nil }
        let index = items.firstIndex(where: { $0.id == id }) ?? (offset >= 0 ? -1 : 0)
        return items[(index + offset + items.count) % items.count]
    }

    func shuffle(excluding id: UUID?) -> Wallpaper? {
        let candidates = items.filter { $0.id != id }
        return candidates.randomElement() ?? items.first
    }

    func importFile(_ source: URL, name: String? = nil, category: String = "All", attribution: WallpaperAttribution? = nil) async throws {
        let ext = source.pathExtension.lowercased()
        guard videoExtensions.contains(ext) || imageExtensions.contains(ext) else {
            throw MediaImportError.unsupported
        }
        importLogger.info("Starting media import (extension: \(ext, privacy: .public))")
        let scopedAccess = source.startAccessingSecurityScopedResource()
        defer { if scopedAccess { source.stopAccessingSecurityScopedResource() } }
        guard source.isFileURL, fileManager.isReadableFile(atPath: source.path) else { throw MediaImportError.unreadable }

        let digest = try await Self.sha256(for: source)
        if let duplicate = items.first(where: { $0.contentHash == digest }) {
            throw MediaImportError.duplicate(existingName: duplicate.name)
        }

        let id = UUID()
        let filename = "\(id.uuidString).\(ext)"
        let posterFilename = "\(id.uuidString).jpg"
        let stagedMedia = root.appendingPathComponent(".\(id.uuidString).importing.\(ext)")
        let stagedPoster = root.appendingPathComponent(".\(id.uuidString).importing.jpg")
        let finalMedia = root.appendingPathComponent(filename)
        let finalPoster = root.appendingPathComponent(posterFilename)
        defer {
            try? fileManager.removeItem(at: stagedMedia)
            try? fileManager.removeItem(at: stagedPoster)
        }

        try await Task.detached(priority: .utility) {
            try FileManager.default.copyItem(at: source, to: stagedMedia)
        }.value
        guard try await Self.sha256(for: stagedMedia) == digest else { throw MediaImportError.unreadable }

        let metadata = try await Self.inspect(stagedMedia, isVideo: videoExtensions.contains(ext))
        try await Self.makePoster(from: stagedMedia, isVideo: videoExtensions.contains(ext), to: stagedPoster)
        guard fileManager.fileExists(atPath: stagedPoster.path) else { throw MediaImportError.unreadable }

        // Both final paths are on the managed-library volume. The row is committed only after both moves.
        try fileManager.moveItem(at: stagedMedia, to: finalMedia)
        do { try fileManager.moveItem(at: stagedPoster, to: finalPoster) }
        catch { try? fileManager.removeItem(at: finalMedia); throw error }

        let item = Wallpaper(id: id,
                             name: name ?? source.deletingPathExtension().lastPathComponent,
                             filename: filename,
                             posterFilename: posterFilename,
                             kind: videoExtensions.contains(ext) ? "Video" : "Still",
                             width: metadata.width,
                             height: metadata.height,
                             duration: metadata.duration,
                             category: category,
                             contentHash: digest,
                             addedAt: .now,
                             sourceName: attribution?.sourceName,
                             sourcePageURL: attribution?.sourcePageURL,
                             creatorName: attribution?.creatorName,
                             licenseName: attribution?.licenseName,
                             licenseURL: attribution?.licenseURL,
                             attribution: attribution?.attribution,
                             fileSize: (try? fileManager.attributesOfItem(atPath: finalMedia.path)[.size] as? NSNumber)?.int64Value)
        items.insert(item, at: 0)
        selectedID = id
        do { try persist() }
        catch {
            items.removeAll { $0.id == id }
            try? fileManager.removeItem(at: finalMedia)
            try? fileManager.removeItem(at: finalPoster)
            throw error
        }
        importLogger.info("Committed wallpaper \(id.uuidString, privacy: .public) (\(item.kind, privacy: .public), \(item.width)x\(item.height))")
    }

    private func load() {
        guard fileManager.fileExists(atPath: indexURL.path) else { return }
        do {
            let data = try Data(contentsOf: indexURL)
            let decoder = JSONDecoder()
            if let document = try? decoder.decode(LibraryDocument.self, from: data), document.schemaVersion <= LibraryDocument.currentSchema {
                items = document.items.filter { fileManager.fileExists(atPath: file(for: $0).path) }
                collections = document.collections
                activeID = document.activeID.flatMap { id in items.contains(where: { $0.id == id }) ? id : nil }
                wantsPlayback = document.wantsPlayback
                if document.schemaVersion < LibraryDocument.currentSchema { try persist() }
            } else {
                // Read the original prototype's array catalog as an in-place migration.
                items = try decoder.decode([Wallpaper].self, from: data).filter { fileManager.fileExists(atPath: file(for: $0).path) }
                collections = []
                activeID = nil
                try persist()
            }
            selectedID = activeID ?? items.first?.id
            WidgetSharedData.publishFavorite(from: items, libraryRoot: root)
        } catch {
            let backup = indexURL.appendingPathExtension("corrupt-\(Int(Date.now.timeIntervalSince1970))")
            try? fileManager.copyItem(at: indexURL, to: backup)
            let failure = error as NSError
            logger.error("Library catalog could not be decoded; preserved recovery copy (\(failure.domain, privacy: .public), \(failure.code, privacy: .public))")
        }
    }

    private func persist() throws {
        try fileManager.createDirectory(at: indexURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let document = LibraryDocument(schemaVersion: LibraryDocument.currentSchema, items: items, activeID: activeID, wantsPlayback: wantsPlayback, collections: collections)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(document)
        try data.write(to: indexURL, options: .atomic)
    }

    private func recoverInterruptedImports() {
        guard let contents = try? fileManager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil) else { return }
        for url in contents where url.lastPathComponent.hasPrefix(".") && url.lastPathComponent.contains(".importing") {
            try? fileManager.removeItem(at: url)
        }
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

    private static func inspect(_ url: URL, isVideo: Bool) async throws -> (width: Int, height: Int, duration: Double?) {
        if isVideo {
            let asset = AVURLAsset(url: url)
            guard try await asset.load(.isPlayable), let track = try await asset.loadTracks(withMediaType: .video).first else { throw MediaImportError.unreadable }
            let (naturalSize, transform) = try await track.load(.naturalSize, .preferredTransform)
            let rect = CGRect(origin: .zero, size: naturalSize).applying(transform).standardized
            let duration = CMTimeGetSeconds(try await asset.load(.duration))
            guard rect.width.isFinite, rect.height.isFinite, rect.width > 0, rect.height > 0 else { throw MediaImportError.invalidMetadata }
            return (Int(rect.width.rounded()), Int(rect.height.rounded()), duration.isFinite && duration > 0 ? duration : nil)
        }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(source) > 0,
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int, let height = props[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0 else { throw MediaImportError.unreadable }
        return (width, height, nil)
    }

    private static func makePoster(from sourceURL: URL, isVideo: Bool, to destinationURL: URL) async throws {
        let image: CGImage
        if isVideo {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: sourceURL))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 1280, height: 1280)
            let (frame, _) = try await generator.image(at: .zero)
            image = frame
        } else {
            guard let source = CGImageSourceCreateWithURL(sourceURL as CFURL, nil),
                  let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: 1280,
                    kCGImageSourceCreateThumbnailWithTransform: true
                  ] as CFDictionary) else { throw MediaImportError.unreadable }
            image = thumbnail
        }
        guard let destination = CGImageDestinationCreateWithURL(destinationURL as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else { throw MediaImportError.unreadable }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw MediaImportError.unreadable }
    }
}
