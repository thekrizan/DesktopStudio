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

    init(id: UUID, name: String, filename: String, posterFilename: String?, kind: String, width: Int, height: Int, duration: Double?, category: String, contentHash: String?, addedAt: Date, isFavorite: Bool = false, sourceName: String? = nil, sourcePageURL: URL? = nil, creatorName: String? = nil, licenseName: String? = nil, licenseURL: URL? = nil, attribution: String? = nil, fileSize: Int64? = nil) {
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
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, filename, posterFilename, kind, width, height, duration, category, contentHash, addedAt, isFavorite, sourceName, sourcePageURL, creatorName, licenseName, licenseURL, attribution, fileSize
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
    }
}

struct LibraryDocument: Codable {
    static let currentSchema = 3
    var schemaVersion: Int
    var items: [Wallpaper]
    var activeID: UUID?
    var wantsPlayback: Bool
    var collections: [WallpaperCollection]

    init(schemaVersion: Int, items: [Wallpaper], activeID: UUID?, wantsPlayback: Bool, collections: [WallpaperCollection] = []) {
        self.schemaVersion = schemaVersion
        self.items = items
        self.activeID = activeID
        self.wantsPlayback = wantsPlayback
        self.collections = collections
    }

    private enum CodingKeys: String, CodingKey { case schemaVersion, items, activeID, wantsPlayback, collections }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try values.decode(Int.self, forKey: .schemaVersion)
        items = try values.decode([Wallpaper].self, forKey: .items)
        activeID = try values.decodeIfPresent(UUID.self, forKey: .activeID)
        wantsPlayback = try values.decodeIfPresent(Bool.self, forKey: .wantsPlayback) ?? true
        collections = try values.decodeIfPresent([WallpaperCollection].self, forKey: .collections) ?? []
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
}

enum MediaImportError: LocalizedError {
    case unsupported
    case unreadable
    case duplicate(existingName: String)
    case invalidMetadata

    var errorDescription: String? {
        switch self {
        case .unsupported: "Choose an image, GIF, MP4, MOV, or M4V file."
        case .unreadable: "Studio couldn’t read this media file. The library was left unchanged."
        case .duplicate(let name): "This file is already in your library as ‘\(name)’."
        case .invalidMetadata: "Studio couldn’t read valid dimensions or duration from this file."
        }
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
