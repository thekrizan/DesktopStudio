import Foundation

struct Wallpaper: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    var name: String
    var filename: String
    var posterFilename: String?
    var kind: String
    var width: Int
    var height: Int
    var duration: Double?
    var category: String
    var contentHash: String?
    var addedAt: Date
    var isFavorite: Bool
    var sourceName: String?
    var sourcePageURL: URL?
    var creatorName: String?
    var licenseName: String?
    var licenseURL: URL?
    var attribution: String?
    var fileSize: Int64?
    var sourceContentID: String?

    init(id: UUID, name: String, filename: String, posterFilename: String?, kind: String, width: Int, height: Int, duration: Double?, category: String, contentHash: String?, addedAt: Date, isFavorite: Bool = false, sourceName: String? = nil, sourcePageURL: URL? = nil, creatorName: String? = nil, licenseName: String? = nil, licenseURL: URL? = nil, attribution: String? = nil, fileSize: Int64? = nil, sourceContentID: String? = nil) {
        self.id = id
        self.name = name
        self.filename = filename
        self.posterFilename = posterFilename
        self.kind = kind
        self.width = width
        self.height = height
        self.duration = duration
        self.category = category
        self.contentHash = contentHash
        self.addedAt = addedAt
        self.isFavorite = isFavorite
        self.sourceName = sourceName
        self.sourcePageURL = sourcePageURL
        self.creatorName = creatorName
        self.licenseName = licenseName
        self.licenseURL = licenseURL
        self.attribution = attribution
        self.fileSize = fileSize
        self.sourceContentID = sourceContentID
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, filename, posterFilename, kind, width, height, duration, category, contentHash, addedAt, isFavorite, sourceName, sourcePageURL, creatorName, licenseName, licenseURL, attribution, fileSize, sourceContentID
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        filename = try values.decode(String.self, forKey: .filename)
        posterFilename = try values.decodeIfPresent(String.self, forKey: .posterFilename)
        kind = try values.decode(String.self, forKey: .kind)
        width = try values.decode(Int.self, forKey: .width)
        height = try values.decode(Int.self, forKey: .height)
        duration = try values.decodeIfPresent(Double.self, forKey: .duration)
        category = try values.decode(String.self, forKey: .category)
        contentHash = try values.decodeIfPresent(String.self, forKey: .contentHash)
        addedAt = try values.decode(Date.self, forKey: .addedAt)
        isFavorite = try values.decodeIfPresent(Bool.self, forKey: .isFavorite) ?? false
        sourceName = try values.decodeIfPresent(String.self, forKey: .sourceName)
        sourcePageURL = try values.decodeIfPresent(URL.self, forKey: .sourcePageURL)
        creatorName = try values.decodeIfPresent(String.self, forKey: .creatorName)
        licenseName = try values.decodeIfPresent(String.self, forKey: .licenseName)
        licenseURL = try values.decodeIfPresent(URL.self, forKey: .licenseURL)
        attribution = try values.decodeIfPresent(String.self, forKey: .attribution)
        fileSize = try values.decodeIfPresent(Int64.self, forKey: .fileSize)
        sourceContentID = try values.decodeIfPresent(String.self, forKey: .sourceContentID)
    }
}

struct LibraryDocument: Codable {
    static let currentSchema = 5
    var schemaVersion: Int
    var items: [Wallpaper]
    var activeID: UUID?
    var wantsPlayback: Bool
    var collections: [WallpaperCollection]
    var displayAssignments: [String: DisplayAssignment]
    var displayMode: DisplayAssignmentMode
    var recentlyUsedIDs: [UUID]

    init(schemaVersion: Int, items: [Wallpaper], activeID: UUID?, wantsPlayback: Bool, collections: [WallpaperCollection] = [], displayAssignments: [String: DisplayAssignment] = [:], displayMode: DisplayAssignmentMode = .sameOnAll, recentlyUsedIDs: [UUID] = []) {
        self.schemaVersion = schemaVersion
        self.items = items
        self.activeID = activeID
        self.wantsPlayback = wantsPlayback
        self.collections = collections
        self.displayAssignments = displayAssignments
        self.displayMode = displayMode
        self.recentlyUsedIDs = recentlyUsedIDs
    }

    private enum CodingKeys: String, CodingKey { case schemaVersion, items, activeID, wantsPlayback, collections, displayAssignments, displayMode, recentlyUsedIDs }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decode(Int.self, forKey: .schemaVersion)
        items = try values.decode([Wallpaper].self, forKey: .items)
        activeID = try values.decodeIfPresent(UUID.self, forKey: .activeID)
        wantsPlayback = try values.decodeIfPresent(Bool.self, forKey: .wantsPlayback) ?? true
        collections = try values.decodeIfPresent([WallpaperCollection].self, forKey: .collections) ?? []
        displayAssignments = try values.decodeIfPresent([String: DisplayAssignment].self, forKey: .displayAssignments) ?? [:]
        displayMode = try values.decodeIfPresent(DisplayAssignmentMode.self, forKey: .displayMode) ?? .sameOnAll
        recentlyUsedIDs = try values.decodeIfPresent([UUID].self, forKey: .recentlyUsedIDs) ?? []
    }
}

enum DisplayAssignmentMode: String, Codable, Sendable {
    case sameOnAll
    case independent
}

enum NewDisplayPolicy: String, Codable, CaseIterable, Sendable {
    case usePrimary
    case useCurrentWallpaper
    case ask
    case leaveUnchanged

    var title: String {
        switch self {
        case .usePrimary: "Use primary display wallpaper"
        case .useCurrentWallpaper: "Use the same wallpaper everywhere"
        case .ask: "Ask me"
        case .leaveUnchanged: "Leave unchanged"
        }
    }
}

enum WallpaperScaling: String, Codable, CaseIterable, Sendable {
    case fill
    case fit
    case stretch

    var title: String {
        switch self {
        case .fill: "Fill"
        case .fit: "Fit"
        case .stretch: "Stretch"
        }
    }
}

struct DisplayAssignment: Codable, Hashable, Sendable {
    var displayID: String
    var fingerprint: String
    var displayName: String
    var wallpaperID: UUID
    var lastKnownWidth: Double
    var lastKnownHeight: Double
    var isPaused: Bool
    var scaling: WallpaperScaling
    var resumeWhileGloballyPaused: Bool

    private enum CodingKeys: String, CodingKey { case displayID, fingerprint, displayName, wallpaperID, lastKnownWidth, lastKnownHeight, isPaused, scaling, resumeWhileGloballyPaused }

    init(displayID: String, fingerprint: String, displayName: String, wallpaperID: UUID, lastKnownWidth: Double, lastKnownHeight: Double, isPaused: Bool = false, scaling: WallpaperScaling = .fill, resumeWhileGloballyPaused: Bool = false) {
        self.displayID = displayID
        self.fingerprint = fingerprint
        self.displayName = displayName
        self.wallpaperID = wallpaperID
        self.lastKnownWidth = lastKnownWidth
        self.lastKnownHeight = lastKnownHeight
        self.isPaused = isPaused
        self.scaling = scaling
        self.resumeWhileGloballyPaused = resumeWhileGloballyPaused
    }

    func rebased(displayID: String, fingerprint: String, displayName: String,
                 width: Double, height: Double) -> Self {
        var result = self
        result.displayID = displayID
        result.fingerprint = fingerprint
        result.displayName = displayName
        result.lastKnownWidth = width
        result.lastKnownHeight = height
        return result
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        displayID = try values.decode(String.self, forKey: .displayID)
        fingerprint = try values.decode(String.self, forKey: .fingerprint)
        displayName = try values.decode(String.self, forKey: .displayName)
        wallpaperID = try values.decode(UUID.self, forKey: .wallpaperID)
        lastKnownWidth = try values.decodeIfPresent(Double.self, forKey: .lastKnownWidth) ?? 0
        lastKnownHeight = try values.decodeIfPresent(Double.self, forKey: .lastKnownHeight) ?? 0
        isPaused = try values.decodeIfPresent(Bool.self, forKey: .isPaused) ?? false
        scaling = try values.decodeIfPresent(WallpaperScaling.self, forKey: .scaling) ?? .fill
        resumeWhileGloballyPaused = try values.decodeIfPresent(Bool.self, forKey: .resumeWhileGloballyPaused) ?? false
    }
}

enum DisplayAssignmentResolver {
    static func resolve(displayID: String, fingerprint: String, assignments: [String: DisplayAssignment]) -> DisplayAssignment? {
        if let exact = assignments[displayID] { return exact }
        let matches = assignments.values.filter { !$0.fingerprint.isEmpty && $0.fingerprint == fingerprint }
        return matches.count == 1 ? matches.first : nil
    }
}

struct WallpaperCollection: Codable, Identifiable, Hashable, Sendable {
    let id: UUID
    var name: String
    var wallpaperIDs: [UUID]
    let createdAt: Date
}

struct WallpaperAttribution: Sendable {
    var sourceName: String
    var sourcePageURL: URL
    var creatorName: String
    var licenseName: String
    var licenseURL: URL
    var attribution: String
    var contentID: String? = nil
}

enum MediaImportError: LocalizedError {
    case unsupported
    case unreadable
    case duplicate(existingName: String)
    case invalidMetadata
    case tooLarge

    var errorDescription: String? {
        switch self {
        case .unsupported: "Choose a JPEG, PNG, HEIC, TIFF, GIF, MP4, MOV, or M4V file."
        case .unreadable: "Studio couldn’t read this media file. The library was left unchanged."
        case .duplicate(let name): "This file is already in your library as ‘\(name)’."
        case .invalidMetadata: "Studio couldn’t read valid dimensions or duration from this file."
        case .tooLarge: "This file exceeds Studio’s 2 GiB import limit. Choose a smaller file."
        }
    }
}

final class ImportCancellationToken: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false

    var isCancelled: Bool { lock.withLock { cancelled } }
    func cancel() { lock.withLock { cancelled = true } }
    func checkCancellation() throws {
        if isCancelled { throw CancellationError() }
    }
}

struct WallpaperImportProgress: Equatable {
    var completed: Int
    var total: Int
    var filename: String
    var phase: String
}

struct WallpaperImportFailure: Equatable {
    var filename: String
    var message: String
}

struct WallpaperImportBatchResult: Equatable {
    var imported: [String] = []
    var previewsMissing: [String] = []
    var duplicates: [String] = []
    var failures: [WallpaperImportFailure] = []
    var cancelled = false

    func summary(total: Int, processed: Int) -> String {
        var lines: [String] = []
        if !imported.isEmpty { lines.append("Imported \(imported.count) wallpaper\(imported.count == 1 ? "" : "s").") }
        if !previewsMissing.isEmpty { lines.append("Preview not generated for: \(previewsMissing.joined(separator: ", ")). The wallpaper is still in My Library.") }
        if !duplicates.isEmpty { lines.append("Skipped \(duplicates.count) duplicate\(duplicates.count == 1 ? "" : "s"): \(duplicates.joined(separator: ", ")).") }
        if !failures.isEmpty {
            lines.append(contentsOf: failures.prefix(4).map { "\($0.filename): \($0.message)" })
            if failures.count > 4 { lines.append("And \(failures.count - 4) more file(s) failed.") }
        }
        if cancelled { lines.append("Import cancelled after \(processed) of \(total) file(s).") }
        return lines.isEmpty ? "No wallpapers were imported." : lines.joined(separator: "\n")
    }
}

enum CollectionError: LocalizedError {
    case emptyName
    case duplicateName

    var errorDescription: String? {
        switch self {
        case .emptyName: "Enter a name for this collection."
        case .duplicateName: "A collection with that name already exists."
        }
    }
}
