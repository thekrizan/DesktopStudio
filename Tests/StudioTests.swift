import XCTest
@testable import Studio

final class StudioTests: XCTestCase {
    func testWallpaperRoundTripCodable() throws {
        let item = Wallpaper(id: UUID(), name: "Example", filename: "sample.png", posterFilename: "sample.jpg", kind: "Still", width: 1200, height: 800, duration: nil, category: "All", contentHash: "hash", addedAt: Date(timeIntervalSince1970: 100))
        let decoded = try JSONDecoder().decode(Wallpaper.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(decoded, item)
        let legacy = Data("{\"id\":\"\(item.id.uuidString)\",\"name\":\"Old\",\"filename\":\"old.jpg\",\"kind\":\"Still\",\"width\":1,\"height\":1,\"category\":\"All\",\"addedAt\":0}".utf8)
        XCTAssertFalse(try JSONDecoder().decode(Wallpaper.self, from: legacy).isFavorite)
    }

    func testWallhavenResultsDecodeWithSFWMetadata() throws {
        let data = Data("""
        {"data":[{"id":"abc123","url":"https://wallhaven.cc/w/abc123","resolution":"3840x2160","ratio":"16x9","category":"general","purity":"sfw","path":"https://w.wallhaven.cc/full/ab/wallhaven-abc123.jpg","thumbs":{"large":"https://th.wallhaven.cc/lg/ab/abc123.jpg","original":"https://th.wallhaven.cc/orig/ab/abc123.jpg","small":"https://th.wallhaven.cc/small/ab/abc123.jpg"},"source":""}],"meta":{"current_page":1,"last_page":3,"per_page":24,"total":72}}
        """.utf8)
        let page = try JSONDecoder().decode(WallhavenPage.self, from: data)
        XCTAssertEqual(page.data.first?.id, "abc123")
        XCTAssertEqual(page.data.first?.purity, "sfw")
        XCTAssertEqual(page.data.first?.width, 3840)
        XCTAssertEqual(page.meta.lastPage, 3)
        XCTAssertEqual(WallhavenCategory.anime.apiValue, "010")
    }

    func testStarterCatalogueHasFifteenLicensedEntries() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Resources/starter-wallpapers.json"))
        let catalogue = try XCTUnwrap(StarterCatalogue.decode(data))
        XCTAssertEqual(catalogue.items.count, 15)
        XCTAssertEqual(Set(catalogue.items.map(\.id)).count, 15)
        XCTAssertTrue(catalogue.items.allSatisfy { $0.isRedistributableLicense && $0.sourcePageURL.host == "commons.wikimedia.org" })
        XCTAssertEqual(catalogue.items.filter { $0.category == "Nature" }.count, 4)
        XCTAssertEqual(catalogue.items.filter { $0.category == "Space" }.count, 3)
        XCTAssertFalse(catalogue.items.contains { $0.category.localizedCaseInsensitiveContains("anime") })
    }

    @MainActor
    func testImportIsManagedDeduplicatedAndRestoresAssignment() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("StudioTests-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Media", isDirectory: true)
        let source = base.appendingPathComponent("still.png")
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/pWQAAAAASUVORK5CYII=")!
        try png.write(to: source)

        let library = Library(root: root)
        try await library.importFile(source)
        XCTAssertEqual(library.items.count, 1)
        let imported = try XCTUnwrap(library.items.first)
        XCTAssertTrue(FileManager.default.fileExists(atPath: library.file(for: imported).path))
        XCTAssertNotNil(library.poster(for: imported))
        try library.setActive(imported.id)
        try library.setWantsPlayback(false)
        library.toggleFavorite(imported.id)
        let collection = try XCTUnwrap(library.createCollection(named: "Evening"))
        try library.add(imported.id, to: collection.id)

        do {
            try await library.importFile(source)
            XCTFail("Expected duplicate import to be rejected")
        } catch let error as MediaImportError {
            guard case .duplicate = error else { return XCTFail("Unexpected error: \(error)") }
        }

        let restored = Library(root: root)
        XCTAssertEqual(restored.items.count, 1)
        XCTAssertEqual(restored.activeID, imported.id)
        XCTAssertFalse(restored.wantsPlayback)
        XCTAssertTrue(restored.items.first?.isFavorite == true)
        XCTAssertEqual(restored.collections.first?.name, "Evening")
        XCTAssertEqual(restored.collections.first?.wallpaperIDs, [imported.id])
    }

    @MainActor
    func testUnsupportedAndCorruptFilesLeaveLibraryUnchanged() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("StudioInvalid-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Media", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let library = Library(root: root)
        let unsupported = base.appendingPathComponent("notes.txt")
        try Data("not wallpaper".utf8).write(to: unsupported)
        do {
            try await library.importFile(unsupported)
            XCTFail("Expected unsupported input rejection")
        } catch let error as MediaImportError {
            guard case .unsupported = error else { return XCTFail("Unexpected error: \(error)") }
        }
        let corrupt = base.appendingPathComponent("broken.png")
        try Data("not a PNG".utf8).write(to: corrupt)
        do {
            try await library.importFile(corrupt)
            XCTFail("Expected corrupt image rejection")
        } catch let error as MediaImportError {
            guard case .unreadable = error else { return XCTFail("Unexpected error: \(error)") }
        }
        XCTAssertTrue(library.items.isEmpty)
        let staged = try FileManager.default.contentsOfDirectory(atPath: root.path)
        XCTAssertTrue(staged.isEmpty)
    }

    @MainActor
    func testLegacyArrayCatalogMigratesToVersionedDocument() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("StudioMigration-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Media", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let id = UUID()
        try Data([0x01]).write(to: root.appendingPathComponent("legacy.jpg"))
        let legacy: [[String: Any]] = [[
            "id": id.uuidString, "name": "Legacy", "filename": "legacy.jpg", "kind": "Still",
            "width": 10, "height": 8, "category": "All", "addedAt": Date(timeIntervalSince1970: 1).timeIntervalSinceReferenceDate
        ]]
        let index = base.appendingPathComponent("library.json")
        try JSONSerialization.data(withJSONObject: legacy).write(to: index)

        let library = Library(root: root)
        XCTAssertEqual(library.items.first?.id, id)
        let migrated = try JSONDecoder().decode(LibraryDocument.self, from: Data(contentsOf: index))
        XCTAssertEqual(migrated.schemaVersion, LibraryDocument.currentSchema)
        XCTAssertEqual(migrated.items.first?.name, "Legacy")
    }

    @MainActor
    func testInterruptedImportFilesAreCleanedAtStartup() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("StudioRecovery-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Media", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let incomplete = root.appendingPathComponent(".orphan.importing")
        try Data([1, 2, 3]).write(to: incomplete)
        defer { try? FileManager.default.removeItem(at: base) }
        _ = Library(root: root)
        XCTAssertFalse(FileManager.default.fileExists(atPath: incomplete.path))
    }
}
