import AppKit
import AVFoundation
import Combine
import CryptoKit
import Foundation
import ImageIO
import UniformTypeIdentifiers
import OSLog

enum ImageSourcePrimaryIndex {
    static func resolve(imageCount: Int, properties: [CFString: Any]) -> Int {
        guard imageCount > 0 else { return 0 }
        let declaredIndex = (properties[kCGImagePropertyPrimaryImage] as? NSNumber)?.intValue ?? 0
        return (0..<imageCount).contains(declaredIndex) ? declaredIndex : 0
    }
}

@MainActor
final class Library: ObservableObject {
    @Published private(set) var items: [Wallpaper] = []
    @Published private(set) var collections: [WallpaperCollection] = []
    @Published var selectedID: UUID?
    @Published private(set) var activeID: UUID?
    @Published private(set) var wantsPlayback = true
    @Published private(set) var displayAssignments: [String: DisplayAssignment] = [:]
    @Published private(set) var displayMode: DisplayAssignmentMode = .sameOnAll
    @Published private(set) var recentlyUsedIDs: [UUID] = []
    @Published var importError: String?
    @Published private(set) var isImporting = false
    @Published private(set) var importProgress: WallpaperImportProgress?
    @Published private(set) var importSummary: String?
    @Published private(set) var loadError: String?

    let root: URL
    private let indexURL: URL
    private let fileManager = FileManager.default
    private let logger = Logger(subsystem: "com.studio.desktop", category: "persistence")
    private let importLogger = Logger(subsystem: "com.studio.desktop", category: "media-import")
    private let videoExtensions: Set<String> = ["mp4", "mov", "m4v"]
    private let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "tif", "tiff", "gif"]
    static let supportedImportExtensions = ["jpg", "jpeg", "png", "heic", "tif", "tiff", "gif", "mp4", "mov", "m4v"]
    static let maximumImportBytes: Int64 = 2 * 1_024 * 1_024 * 1_024
    private var importTask: Task<Void, Never>?
    private var importCancellationToken: ImportCancellationToken?

    init(root: URL? = nil) {
        let support = StudioStorageRoots.applicationSupport
        self.root = root ?? support.appendingPathComponent("Studio/Media", isDirectory: true)
        indexURL = self.root.deletingLastPathComponent().appendingPathComponent("library.json")
        logger.info("Library storage resolved to \(self.root.path, privacy: .private); catalog \(self.indexURL.path, privacy: .private)")
        do {
            try fileManager.createDirectory(at: self.root, withIntermediateDirectories: true)
            load()
        } catch {
            let failure = error as NSError
            logger.error("Library startup failed (\(failure.domain, privacy: .public), \(failure.code, privacy: .public))")
        }
    }

private enum LibraryLoadError: LocalizedError {
    case unsupportedSchema(Int)
    case invalidDocument
    case blockedAfterLoadFailure

    var errorDescription: String? {
        switch self {
        case .unsupportedSchema(let version): "This library uses a newer format (schema \(version)). Update Studio to open it safely."
        case .invalidDocument: "The library file isn’t a supported Studio library format."
        case .blockedAfterLoadFailure: "Library changes are disabled because Studio could not safely load the existing library."
        }
    }
}

    func file(for item: Wallpaper) -> URL { root.appendingPathComponent(item.filename) }
    func poster(for item: Wallpaper) -> URL? { item.posterFilename.map { root.appendingPathComponent($0) } }

    var recentlyUsedWallpapers: [Wallpaper] {
        let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        return recentlyUsedIDs.compactMap { byID[$0] }
    }

    func recordUse(_ id: UUID) {
        guard items.contains(where: { $0.id == id }) else { return }
        let previous = recentlyUsedIDs
        recentlyUsedIDs.removeAll { $0 == id }
        recentlyUsedIDs.insert(id, at: 0)
        recentlyUsedIDs = Array(recentlyUsedIDs.prefix(12))
        do { try persist() }
        catch {
            recentlyUsedIDs = previous
            importError = "Studio couldn’t update recent wallpapers. Your library is unchanged."
            let failure = error as NSError
            logger.error("Could not persist recent wallpaper use (\(failure.domain, privacy: .public), \(failure.code, privacy: .public))")
        }
    }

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
        let oldAssignments = displayAssignments
        wantsPlayback = value
        if !value {
            for key in Array(displayAssignments.keys) { displayAssignments[key]?.resumeWhileGloballyPaused = false }
        }
        do { try persist() } catch { wantsPlayback = old; displayAssignments = oldAssignments; throw error }
    }

    func setDisplayMode(_ mode: DisplayAssignmentMode) throws {
        let old = displayMode
        displayMode = mode
        do { try persist() } catch { displayMode = old; throw error }
    }

    func assignment(for display: StudioDisplay, connectedDisplays: [StudioDisplay]? = nil) -> DisplayAssignment? {
        if let exact = displayAssignments[display.id] { return exact }
        if let connectedDisplays, connectedDisplays.filter({ $0.fingerprint == display.fingerprint }).count != 1 { return nil }
        return DisplayAssignmentResolver.resolve(displayID: display.id, fingerprint: display.fingerprint, assignments: displayAssignments)
    }

    func saveDisplayAssignment(_ assignment: DisplayAssignment, as mode: DisplayAssignmentMode,
                               primary: Bool = false, removingDisplayID: String? = nil) throws {
        let oldAssignments = displayAssignments
        let oldMode = displayMode
        let oldActive = activeID
        if let removingDisplayID, removingDisplayID != assignment.displayID {
            displayAssignments[removingDisplayID] = nil
        }
        displayAssignments[assignment.displayID] = assignment
        displayMode = mode
        if primary { activeID = assignment.wallpaperID }
        do { try persist() }
        catch { displayAssignments = oldAssignments; displayMode = oldMode; activeID = oldActive; throw error }
    }

    func assign(_ wallpaper: Wallpaper, to display: StudioDisplay, connectedDisplays: [StudioDisplay]? = nil) throws {
        guard items.contains(where: { $0.id == wallpaper.id }) else { return }
        var assignment = assignment(for: display, connectedDisplays: connectedDisplays)
            ?? DisplayAssignment(displayID: display.id, fingerprint: display.fingerprint,
                                 displayName: display.name, wallpaperID: wallpaper.id,
                                 lastKnownWidth: display.frameWidth, lastKnownHeight: display.frameHeight)
        let oldDisplayID = assignment.displayID
        assignment = assignment.rebased(displayID: display.id, fingerprint: display.fingerprint,
                                        displayName: display.name, width: display.frameWidth,
                                        height: display.frameHeight)
        assignment.wallpaperID = wallpaper.id
        try saveDisplayAssignment(assignment,
                                  as: .independent,
                                  primary: display.isPrimary,
                                  removingDisplayID: oldDisplayID)
    }

    func assign(_ wallpaper: Wallpaper, to displays: [StudioDisplay]) throws {
        guard items.contains(where: { $0.id == wallpaper.id }) else { return }
        let previousAssignments = displayAssignments
        let previousMode = displayMode
        let previousActive = activeID
        displayMode = .sameOnAll
        activeID = wallpaper.id
        for display in displays {
            displayAssignments[display.id] = DisplayAssignment(displayID: display.id,
                                                               fingerprint: display.fingerprint,
                                                               displayName: display.name,
                                                               wallpaperID: wallpaper.id,
                                                               lastKnownWidth: display.frameWidth,
                                                               lastKnownHeight: display.frameHeight)
        }
        do { try persist() }
        catch { displayAssignments = previousAssignments; displayMode = previousMode; activeID = previousActive; throw error }
    }

    func setDisplayPaused(_ paused: Bool, for display: StudioDisplay, connectedDisplays: [StudioDisplay]? = nil) throws {
        guard var assignment = assignment(for: display, connectedDisplays: connectedDisplays) else { return }
        let old = displayAssignments
        if assignment.displayID != display.id { displayAssignments[assignment.displayID] = nil }
        assignment = assignment.rebased(displayID: display.id, fingerprint: display.fingerprint,
                                        displayName: display.name, width: display.frameWidth,
                                        height: display.frameHeight)
        assignment.isPaused = paused
        assignment.resumeWhileGloballyPaused = !paused && !wantsPlayback
        displayAssignments[display.id] = assignment
        do { try persist() } catch { displayAssignments = old; throw error }
    }

    func setDisplayScaling(_ scaling: WallpaperScaling, for display: StudioDisplay, connectedDisplays: [StudioDisplay]? = nil) throws {
        guard var assignment = assignment(for: display, connectedDisplays: connectedDisplays) else { return }
        let old = displayAssignments
        if assignment.displayID != display.id { displayAssignments[assignment.displayID] = nil }
        assignment = assignment.rebased(displayID: display.id, fingerprint: display.fingerprint,
                                        displayName: display.name, width: display.frameWidth,
                                        height: display.frameHeight)
        assignment.scaling = scaling
        displayAssignments[display.id] = assignment
        do { try persist() } catch { displayAssignments = old; throw error }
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

    func beginImport(_ sources: [URL]) {
        guard !isImporting, !sources.isEmpty else { return }
        importSummary = nil
        importTask = Task { [weak self] in
            guard let self else { return }
            _ = await self.importFiles(sources)
            self.importTask = nil
        }
    }

    func cancelImport() {
        guard isImporting else { return }
        if let progress = importProgress {
            importProgress = WallpaperImportProgress(completed: progress.completed, total: progress.total, filename: progress.filename, phase: "Cancelling…")
        }
        importCancellationToken?.cancel()
        importTask?.cancel()
    }

    func dismissImportSummary() { importSummary = nil }

    func importFiles(_ sources: [URL], cancellationRequested: () -> Bool = { Task.isCancelled }) async -> WallpaperImportBatchResult {
        guard !isImporting, !sources.isEmpty else { return WallpaperImportBatchResult() }
        isImporting = true
        importSummary = nil
        let cancellationToken = ImportCancellationToken()
        importCancellationToken = cancellationToken
        var result = WallpaperImportBatchResult()
        for (index, source) in sources.enumerated() {
            guard !cancellationRequested(), !cancellationToken.isCancelled else { result.cancelled = true; break }
            importProgress = WallpaperImportProgress(completed: index, total: sources.count, filename: source.lastPathComponent, phase: "Validating")
            let previousIDs = Set(items.map(\.id))
            do {
                try await importFile(source, cancellationToken: cancellationToken)
                result.imported.append(source.lastPathComponent)
                if let imported = items.first(where: { !previousIDs.contains($0.id) }), imported.posterFilename == nil {
                    result.previewsMissing.append(source.lastPathComponent)
                }
            } catch is CancellationError {
                result.cancelled = true
                break
            } catch let error as MediaImportError {
                if case .duplicate = error { result.duplicates.append(source.lastPathComponent) }
                else { result.failures.append(WallpaperImportFailure(filename: source.lastPathComponent, message: error.localizedDescription)) }
            } catch {
                result.failures.append(WallpaperImportFailure(filename: source.lastPathComponent, message: error.localizedDescription))
            }
            importProgress = WallpaperImportProgress(completed: index + 1, total: sources.count, filename: source.lastPathComponent, phase: "Processed")
        }
        let processed = result.imported.count + result.duplicates.count + result.failures.count
        importProgress = nil
        isImporting = false
        importCancellationToken = nil
        importSummary = result.summary(total: sources.count, processed: processed)
        return result
    }

    func importFile(_ source: URL, name: String? = nil, category: String = "All", attribution: WallpaperAttribution? = nil, cancellationToken: ImportCancellationToken? = nil) async throws {
        let ext = source.pathExtension.lowercased()
        guard videoExtensions.contains(ext) || imageExtensions.contains(ext) else {
            throw MediaImportError.unsupported
        }
        importLogger.info("Starting media import (extension: \(ext, privacy: .public))")
        let scopedAccess = source.startAccessingSecurityScopedResource()
        defer { if scopedAccess { source.stopAccessingSecurityScopedResource() } }
        guard source.isFileURL, fileManager.isReadableFile(atPath: source.path) else { throw MediaImportError.unreadable }
        let attributes = try fileManager.attributesOfItem(atPath: source.path)
        guard let sourceSize = (attributes[.size] as? NSNumber)?.int64Value, sourceSize > 0 else { throw MediaImportError.unreadable }
        guard sourceSize <= Self.maximumImportBytes else { throw MediaImportError.tooLarge }

        updateImportPhase("Checking duplicate", filename: source.lastPathComponent)
        let digest = try await Self.sha256(for: source, cancellationToken: cancellationToken)
        try Task.checkCancellation()
        try cancellationToken?.checkCancellation()
        if let duplicate = items.first(where: { $0.contentHash == digest }) {
            throw MediaImportError.duplicate(existingName: duplicate.name)
        }

        let id = UUID()
        let filename = "\(id.uuidString).\(ext)"
        let generatedPosterFilename = "\(id.uuidString).jpg"
        let stagedMedia = root.appendingPathComponent(".\(id.uuidString).importing.\(ext)")
        let stagedPoster = root.appendingPathComponent(".\(id.uuidString).importing.jpg")
        let finalMedia = root.appendingPathComponent(filename)
        let finalPoster = root.appendingPathComponent(generatedPosterFilename)
        defer {
            try? fileManager.removeItem(at: stagedMedia)
            try? fileManager.removeItem(at: stagedPoster)
        }

        updateImportPhase("Copying media", filename: source.lastPathComponent)
        try await Task.detached(priority: .utility) {
            let input = try FileHandle(forReadingFrom: source)
            defer { try? input.close() }
            guard FileManager.default.createFile(atPath: stagedMedia.path, contents: nil) else { throw MediaImportError.unreadable }
            let output = try FileHandle(forWritingTo: stagedMedia)
            defer { try? output.close() }
            while let chunk = try input.read(upToCount: 1_048_576), !chunk.isEmpty {
                try cancellationToken?.checkCancellation()
                try output.write(contentsOf: chunk)
            }
        }.value
        try Task.checkCancellation()
        try cancellationToken?.checkCancellation()
        guard try await Self.sha256(for: stagedMedia, cancellationToken: cancellationToken) == digest else { throw MediaImportError.unreadable }
        try Task.checkCancellation()
        try cancellationToken?.checkCancellation()

        updateImportPhase("Reading metadata", filename: source.lastPathComponent)
        let metadata = try await Self.inspect(stagedMedia, isVideo: videoExtensions.contains(ext))
        var hasPoster = false
        updateImportPhase("Generating preview", filename: source.lastPathComponent)
        do {
            try await Self.makePoster(from: stagedMedia, isVideo: videoExtensions.contains(ext), to: stagedPoster)
            hasPoster = fileManager.fileExists(atPath: stagedPoster.path)
        } catch {
            let failure = error as NSError
            importLogger.warning("Could not generate media poster (\(failure.domain, privacy: .public)/\(failure.code)); importing source media without a poster")
        }
        try Task.checkCancellation()
        try cancellationToken?.checkCancellation()
        // Commit source media even when the platform decoder cannot produce a preview frame.
        updateImportPhase("Saving to My Library", filename: source.lastPathComponent)
        try fileManager.moveItem(at: stagedMedia, to: finalMedia)
        if hasPoster {
            do {
                try fileManager.moveItem(at: stagedPoster, to: finalPoster)
            } catch {
                let failure = error as NSError
                importLogger.warning("Could not commit media poster (\(failure.domain, privacy: .public)/\(failure.code)); keeping source media without a poster")
                try? fileManager.removeItem(at: finalPoster)
                hasPoster = false
            }
        }

        let item = Wallpaper(id: id,
                             name: name ?? source.deletingPathExtension().lastPathComponent,
                             filename: filename,
                             posterFilename: hasPoster ? generatedPosterFilename : nil,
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
                             fileSize: (try? fileManager.attributesOfItem(atPath: finalMedia.path)[.size] as? NSNumber)?.int64Value,
                             sourceContentID: attribution?.contentID)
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

    private func updateImportPhase(_ phase: String, filename: String) {
        guard let current = importProgress else { return }
        guard importCancellationToken?.isCancelled != true, current.phase != "Cancelling…" else { return }
        importProgress = WallpaperImportProgress(completed: current.completed, total: current.total, filename: filename, phase: phase)
    }

    private func load() {
        guard fileManager.fileExists(atPath: indexURL.path) else { return }
        do {
            let data = try Data(contentsOf: indexURL)
            let decoder = JSONDecoder()
            if let document = try? decoder.decode(LibraryDocument.self, from: data) {
                guard document.schemaVersion <= LibraryDocument.currentSchema else {
                    throw LibraryLoadError.unsupportedSchema(document.schemaVersion)
                }
                // Keep records even when their media is missing. Filtering them here made
                // a damaged path look like deleted user data and a later save could erase it.
                items = document.items
                collections = document.collections
                activeID = document.activeID.flatMap { id in items.contains(where: { $0.id == id }) ? id : nil }
                wantsPlayback = document.wantsPlayback
                // Keep assignments whose wallpaper is missing so the user can repair them
                // without losing the saved association for a disconnected display.
                displayAssignments = document.displayAssignments
                displayMode = document.displayMode
                let availableIDs = Set(items.map(\.id))
                var seenRecentlyUsed = Set<UUID>()
                recentlyUsedIDs = document.recentlyUsedIDs.filter { availableIDs.contains($0) && seenRecentlyUsed.insert($0).inserted }
                logger.info("Loaded wallpaper library schema \(document.schemaVersion, privacy: .public) with \(document.items.count, privacy: .public) records")
                if document.schemaVersion < LibraryDocument.currentSchema {
                    try backupIndexBeforeMigration()
                    try persist()
                }
            } else {
                // Only migrate the known legacy top-level array. A versioned document
                // that fails decoding must never fall through to an empty library.
                let root = try JSONSerialization.jsonObject(with: data)
                guard root is [Any] else { throw LibraryLoadError.invalidDocument }
                let legacyItems = try decoder.decode([Wallpaper].self, from: data)
                try backupIndexBeforeMigration()
                items = legacyItems
                collections = []
                activeID = nil
                wantsPlayback = true
                displayAssignments = [:]
                displayMode = .sameOnAll
                recentlyUsedIDs = []
                try persist()
            }
            selectedID = activeID ?? items.first?.id
            WidgetSharedData.publishFavorite(from: items, libraryRoot: root)
        } catch {
            let failure = error as NSError
            let message = "Studio couldn’t load its wallpaper library. Your existing library file was left untouched. (\(failure.localizedDescription))"
            loadError = message
            importError = message
            logger.error("Library catalog could not be loaded from \(self.indexURL.path, privacy: .private); source left untouched (\(failure.domain, privacy: .public), \(failure.code, privacy: .public)): \(failure.localizedDescription, privacy: .private)")
        }
    }

    private func backupIndexBeforeMigration() throws {
        guard fileManager.fileExists(atPath: indexURL.path) else { return }
        let stamp = Int(Date.now.timeIntervalSince1970)
        var backup = indexURL.deletingLastPathComponent().appendingPathComponent("library.json.pre-migration-\(stamp).json")
        if fileManager.fileExists(atPath: backup.path) {
            backup = indexURL.deletingLastPathComponent().appendingPathComponent("library.json.pre-migration-\(stamp)-\(UUID().uuidString).json")
        }
        try fileManager.copyItem(at: indexURL, to: backup)
    }

    private func persist() throws {
        guard loadError == nil else { throw LibraryLoadError.blockedAfterLoadFailure }
        try fileManager.createDirectory(at: indexURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let document = LibraryDocument(schemaVersion: LibraryDocument.currentSchema, items: items, activeID: activeID, wantsPlayback: wantsPlayback, collections: collections, displayAssignments: displayAssignments, displayMode: displayMode, recentlyUsedIDs: recentlyUsedIDs)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(document)
        try data.write(to: indexURL, options: .atomic)
    }

    private static func sha256(for url: URL, cancellationToken: ImportCancellationToken? = nil) async throws -> String {
        try await Task.detached(priority: .utility) {
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            var digest = SHA256()
            while let chunk = try handle.read(upToCount: 1_048_576), !chunk.isEmpty {
                try cancellationToken?.checkCancellation()
                digest.update(data: chunk)
            }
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
              let sourceProperties = CGImageSourceCopyProperties(source, nil) as? [CFString: Any],
              let props = CGImageSourceCopyPropertiesAtIndex(source,
                                                              ImageSourcePrimaryIndex.resolve(imageCount: CGImageSourceGetCount(source), properties: sourceProperties),
                                                              nil) as? [CFString: Any],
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
                  CGImageSourceGetCount(source) > 0,
                  let sourceProperties = CGImageSourceCopyProperties(source, nil) as? [CFString: Any],
                  let thumbnail = CGImageSourceCreateThumbnailAtIndex(source,
                                                                       ImageSourcePrimaryIndex.resolve(imageCount: CGImageSourceGetCount(source), properties: sourceProperties), [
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
