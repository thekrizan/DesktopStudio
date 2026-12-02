import XCTest
import AVFoundation
import CoreMedia
import CoreVideo
import QuartzCore
@testable import Studio

final class StudioTests: XCTestCase {
    @MainActor
    func testNowPlayingSamplerRoutesOnlyMediaProviderCommands() async throws {
        let track = DesktopMediaTrack(title: "Fixture Track", artist: "Fixture Artist", album: "Fixture Album",
                                      duration: 180, position: 35, artworkData: nil)
        let provider = TestDesktopMediaProvider(state: .playing(track))
        let sampler = DesktopMediaSampler(provider: provider)
        let widgetID = UUID()
        sampler.acquire(widgetID)
        XCTAssertEqual(sampler.state, .disconnected)
        sampler.connect()
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(sampler.state, .playing(track))

        sampler.perform(.next)
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(provider.transports, [.next])
        XCTAssertEqual(sampler.state, .playing(track))

        sampler.release(widgetID)
        sampler.stop()
        XCTAssertEqual(sampler.state, .disconnected)
    }

    @MainActor
    func testSpotifyScriptingValuesAreSecondsAndTrackURIIsPreserved() {
        let state = SpotifyMediaProvider.track(state: "playing", title: "Signal", artist: "Artist",
                                               album: "Record", artworkURL: "https://i.scdn.co/image/cover",
                                               spotifyURI: "spotify:track:abc123", durationSeconds: "247.5",
                                               positionSeconds: "32.25")
        guard case .playing(let track) = state else { return XCTFail("Expected a real playing track") }
        XCTAssertEqual(track.duration, 247.5, accuracy: 0.001)
        XCTAssertEqual(track.position, 32.25, accuracy: 0.001)
        XCTAssertEqual(track.spotifyURI, "spotify:track:abc123")
        XCTAssertEqual(track.source, .spotify)
        XCTAssertEqual(track.artworkURL?.host, "i.scdn.co")
    }

    @MainActor
    func testSpotifyPausedAndStoppedStatesMapWithoutInventingTrackData() {
        let paused = SpotifyMediaProvider.track(state: "paused", title: "Quiet", artist: "Artist",
                                                album: "Album", artworkURL: "", spotifyURI: "spotify:track:q",
                                                durationSeconds: "180", positionSeconds: "240")
        guard case .paused(let track) = paused else { return XCTFail("Expected Spotify paused state") }
        XCTAssertEqual(track.position, 180, "Position must be in seconds and bounded by duration")
        XCTAssertEqual(SpotifyMediaProvider.track(state: "stopped", title: "", artist: "", album: "",
                                                    artworkURL: "", spotifyURI: "", durationSeconds: "0",
                                                    positionSeconds: "0"), .stopped(source: .spotify))
    }

    @MainActor
    func testSpotifyPollingHandlesInstalledAndMissingAppsWithoutLaunchingThem() async throws {
        let provider = SpotifyMediaProvider()
        try XCTSkipIf(provider.isRunning, "Spotify is already running; do not inspect or change its playback state in a unit test")

        let installed = provider.isInstalled
        let state = await provider.snapshot()
        guard case .unavailable(let message) = state else {
            return XCTFail("Expected a safe unavailable state when Spotify is not running")
        }

        if installed {
            XCTAssertTrue(message.localizedCaseInsensitiveContains("not running"),
                          "An installed but stopped Spotify app should be reported as not running")
        } else {
            XCTAssertTrue(message.localizedCaseInsensitiveContains("not installed"),
                          "CI hosts without Spotify should report that it is not installed")
        }
        XCTAssertFalse(provider.isRunning, "Polling must not launch Spotify")
    }

    @MainActor
    func testExplicitMediaSelectionRoutesCommandsOnlyToThatProvider() async throws {
        let appleTrack = DesktopMediaTrack(title: "Apple", artist: "A", album: "A", duration: 120, position: 4, artworkData: nil)
        let spotifyTrack = DesktopMediaTrack(title: "Spotify", artist: "S", album: "S", duration: 180, position: 7, artworkData: nil, source: .spotify)
        let apple = TestDesktopMediaProvider(state: .playing(appleTrack), source: .appleMusic)
        let spotify = TestDesktopMediaProvider(state: .playing(spotifyTrack), source: .spotify)
        let sampler = DesktopMediaSampler(selection: .spotify, appleMusic: apple, spotify: spotify)
        sampler.connect()
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(sampler.state, .playing(spotifyTrack))
        sampler.perform(.next)
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(spotify.transports, [.next])
        sampler.perform(.seek(54.5))
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(spotify.transports, [.next, .seek(54.5)])
        XCTAssertTrue(apple.transports.isEmpty)
    }

    @MainActor
    func testAutomaticMediaSelectionPrefersSpotifyWhenBothArePlaying() async throws {
        let apple = TestDesktopMediaProvider(state: .playing(DesktopMediaTrack(title: "Apple", artist: "A", album: "A", duration: 120, position: 4, artworkData: nil)), source: .appleMusic)
        let spotifyTrack = DesktopMediaTrack(title: "Spotify", artist: "S", album: "S", duration: 180, position: 7, artworkData: nil, source: .spotify)
        let spotify = TestDesktopMediaProvider(state: .playing(spotifyTrack), source: .spotify)
        let sampler = DesktopMediaSampler(selection: .automatic, appleMusic: apple, spotify: spotify)
        sampler.connect()
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(sampler.state, .playing(spotifyTrack))
        sampler.perform(.playPause)
        try await Task.sleep(for: .milliseconds(20))
        XCTAssertEqual(spotify.transports, [.playPause])
        XCTAssertTrue(apple.transports.isEmpty)
    }

    func testPlaybackStateReducerReportsActualTransportSeparatelyFromReadiness() {
        XCTAssertEqual(WallpaperPlaybackStateReducer.resolve(isReady: false, hasPresentedFrame: false, timeControl: .playing), .preparing)
        XCTAssertEqual(WallpaperPlaybackStateReducer.resolve(isReady: true, hasPresentedFrame: false, timeControl: .playing), .preparing)
        XCTAssertEqual(WallpaperPlaybackStateReducer.resolve(isReady: true, hasPresentedFrame: false, timeControl: .waiting), .waiting)
        XCTAssertEqual(WallpaperPlaybackStateReducer.resolve(isReady: true, hasPresentedFrame: true, timeControl: .playing), .playing)
        XCTAssertEqual(WallpaperPlaybackStateReducer.resolve(isReady: true, hasPresentedFrame: false, timeControl: .paused), .paused)
    }

    func testPlaybackSummaryDoesNotHideMixedDisplayStates() {
        XCTAssertEqual(WallpaperPlaybackSummary.resolve([.playing]), "Playing")
        XCTAssertEqual(WallpaperPlaybackSummary.resolve([.unassigned]), "Choose a wallpaper")
        XCTAssertEqual(WallpaperPlaybackSummary.resolve([.playing, .paused]), "1 playing · 1 paused")
        XCTAssertEqual(WallpaperPlaybackSummary.resolve([.playing, .playing, .failed, .unassigned]),
                       "2 playing · 1 playback failed")
    }

    func testWallpaperResourcePolicyShedsPausedOutputsOnWarningAndAllOutputsOnCritical() {
        XCTAssertFalse(WallpaperResourcePolicy.shouldSuspendVideo(pressure: .normal,
                                                                  playbackRequested: true,
                                                                  alreadySuspended: false))
        XCTAssertFalse(WallpaperResourcePolicy.shouldSuspendVideo(pressure: .warning,
                                                                  playbackRequested: true,
                                                                  alreadySuspended: false))
        XCTAssertTrue(WallpaperResourcePolicy.shouldSuspendVideo(pressure: .warning,
                                                                 playbackRequested: false,
                                                                 alreadySuspended: false))
        XCTAssertTrue(WallpaperResourcePolicy.shouldSuspendVideo(pressure: .critical,
                                                                 playbackRequested: true,
                                                                 alreadySuspended: false))
        XCTAssertTrue(WallpaperResourcePolicy.shouldSuspendVideo(pressure: .normal,
                                                                 playbackRequested: false,
                                                                 alreadySuspended: true))
        XCTAssertFalse(WallpaperResourcePolicy.shouldSuspendVideo(pressure: .normal,
                                                                  playbackRequested: true,
                                                                  alreadySuspended: true))
    }

    func testLiveWallpaperTransferPolicyRejectsEmptyAndOversizedAssets() {
        XCTAssertFalse(LiveWallpaperTransferPolicy.allows(size: 0))
        XCTAssertTrue(LiveWallpaperTransferPolicy.allows(size: 1))
        XCTAssertTrue(LiveWallpaperTransferPolicy.allows(size: LiveWallpaperTransferPolicy.maximumBytes))
        XCTAssertFalse(LiveWallpaperTransferPolicy.allows(size: LiveWallpaperTransferPolicy.maximumBytes + 1))
        XCTAssertTrue(LiveWallpaperTransferPolicy.checksumMatches(expected: nil, actual: "anything"))
        XCTAssertTrue(LiveWallpaperTransferPolicy.checksumMatches(expected: "ABCD", actual: "abcd"))
        XCTAssertFalse(LiveWallpaperTransferPolicy.checksumMatches(expected: "abcd", actual: "different"))
    }

    func testDesktopWidgetSceneDocumentRoundTripsThroughAtomicStore() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("StudioWidgets-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let fileURL = root.appendingPathComponent("scenes.json")
        let displayID = UUID().uuidString
        let widget = DesktopWidgetInstance(id: UUID(), kind: .clockDate, displayID: displayID,
                                           x: 0.72, y: 0.04, width: 0.24, height: 0.18,
                                           isLocked: false, groupID: nil, configuration: ["format": "24-hour"])
        let scene = DesktopScene(id: UUID(), name: "Quiet Morning", wallpaperAssignments: [displayID: UUID()], widgets: [widget])
        let document = DesktopWidgetDocument(activeSceneID: scene.id, scenes: [scene])
        let store = DesktopWidgetDocumentStore(fileURL: fileURL)

        try store.save(document)
        XCTAssertEqual(try store.load(), document)
        XCTAssertTrue(String(decoding: try Data(contentsOf: fileURL), as: UTF8.self).contains("\"schemaVersion\""))

        let legacySceneJSON = """
        {"schemaVersion":1,"activeSceneID":"\(scene.id.uuidString)","scenes":[{"id":"\(scene.id.uuidString)","name":"Legacy Layout","wallpaperAssignments":{},"widgets":[]}]}
        """
        let legacyDocument = try JSONDecoder().decode(DesktopWidgetDocument.self, from: Data(legacySceneJSON.utf8)).validated()
        XCTAssertEqual(legacyDocument.scenes.first?.performanceProfile, "automatic")
        XCTAssertNil(legacyDocument.scenes.first?.packageID)
    }

    func testDesktopWidgetSceneValidationRejectsUnknownDisplaysAndInvalidLayouts() throws {
        let widget = DesktopWidgetInstance(id: UUID(), kind: .tasks, displayID: "display-index-0", x: 0.9, y: 0.2,
                                           width: 0.2, height: 0.3, isLocked: false, groupID: nil, configuration: [:])
        let scene = DesktopScene(id: UUID(), name: "Broken", wallpaperAssignments: [:], widgets: [widget])
        let document = DesktopWidgetDocument(activeSceneID: scene.id, scenes: [scene])

        XCTAssertThrowsError(try document.validated()) { error in
            XCTAssertEqual(error as? DesktopWidgetDocument.ValidationError, .invalidDisplayID)
        }
        var geometryWidget = widget
        geometryWidget.displayID = UUID().uuidString
        let badGeometryScene = DesktopScene(id: UUID(), name: "Bad bounds", wallpaperAssignments: [:], widgets: [geometryWidget])
        XCTAssertThrowsError(try DesktopWidgetDocument(scenes: [badGeometryScene]).validated()) { error in
            XCTAssertEqual(error as? DesktopWidgetDocument.ValidationError, .invalidGeometry)
        }
        XCTAssertEqual(DesktopWidgetKind.allCases.count, 20)
        XCTAssertEqual(DesktopWidgetKind.desktopRuntimeAvailable.count, 20)
    }

    func testDesktopWidgetAlignmentPreservesSizeAndUsesDisplayEdges() {
        let size = (width: 0.3, height: 0.2)
        let left = DesktopWidgetLayoutMath.alignedRect(x: 0.4, y: 0.4, width: size.width, height: size.height, to: .left)
        let centerX = DesktopWidgetLayoutMath.alignedRect(x: 0.4, y: 0.4, width: size.width, height: size.height, to: .horizontalCenter)
        let right = DesktopWidgetLayoutMath.alignedRect(x: 0.4, y: 0.4, width: size.width, height: size.height, to: .right)
        let top = DesktopWidgetLayoutMath.alignedRect(x: 0.4, y: 0.4, width: size.width, height: size.height, to: .top)
        let centerY = DesktopWidgetLayoutMath.alignedRect(x: 0.4, y: 0.4, width: size.width, height: size.height, to: .verticalCenter)
        let bottom = DesktopWidgetLayoutMath.alignedRect(x: 0.4, y: 0.4, width: size.width, height: size.height, to: .bottom)

        XCTAssertEqual(left.minX, 0)
        XCTAssertEqual(centerX.minX, 0.35, accuracy: 0.0001)
        XCTAssertEqual(right.maxX, 1, accuracy: 0.0001)
        XCTAssertEqual(top.maxY, 1, accuracy: 0.0001)
        XCTAssertEqual(centerY.minY, 0.4, accuracy: 0.0001)
        XCTAssertEqual(bottom.minY, 0)
        XCTAssertEqual(left.width, size.width, accuracy: 0.0001)
        XCTAssertEqual(left.height, size.height, accuracy: 0.0001)
    }

    func testDesktopWidgetGridSnapRoundsToLogicalPointsAndKeepsWidgetOnScreen() {
        let snapped = DesktopWidgetLayoutMath.snappedOrigin(x: 0.08, y: 0.10, width: 0.4, height: 0.3,
                                                             displayWidth: 1_920, displayHeight: 1_080)
        XCTAssertEqual(Double(snapped.x) * 1_920, 160, accuracy: 0.0001)
        XCTAssertEqual(Double(snapped.y) * 1_080, 112, accuracy: 0.0001)

        let edge = DesktopWidgetLayoutMath.snappedOrigin(x: 0.99, y: 0.99, width: 0.4, height: 0.3,
                                                          displayWidth: 1_920, displayHeight: 1_080)
        XCTAssertGreaterThanOrEqual(edge.x, 0)
        XCTAssertGreaterThanOrEqual(edge.y, 0)
        XCTAssertLessThanOrEqual(edge.x + 0.4, 1.0001)
        XCTAssertLessThanOrEqual(edge.y + 0.3, 1.0001)
    }

    func testWidgetInteractionUsesGlobalCoordinatesAndRoundTripsNegativeDisplayBounds() {
        let external = CGRect(x: -1_280, y: -120, width: 1_280, height: 1_024)
        let frame = DesktopWidgetInteractionMath.globalFrame(x: 0.25, y: 0.2, width: 0.3, height: 0.25, in: external)
        XCTAssertEqual(frame.minX, -960, accuracy: 0.001)
        XCTAssertEqual(frame.minY, 84.8, accuracy: 0.001)
        let normalized = DesktopWidgetInteractionMath.normalizedFrame(frame, in: external)
        XCTAssertEqual(normalized.x, 0.25, accuracy: 0.0001)
        XCTAssertEqual(normalized.y, 0.2, accuracy: 0.0001)
        XCTAssertEqual(normalized.width, 0.3, accuracy: 0.0001)
        XCTAssertEqual(normalized.height, 0.25, accuracy: 0.0001)

        let moved = DesktopWidgetInteractionMath.moved(frame, by: CGSize(width: -700, height: -300), within: [CGRect(x: 0, y: 0, width: 1_920, height: 1_080), external])
        XCTAssertGreaterThanOrEqual(moved.minX, external.minX)
        XCTAssertLessThanOrEqual(moved.maxX, external.maxX)
        XCTAssertGreaterThanOrEqual(moved.minY, external.minY)
        XCTAssertLessThanOrEqual(moved.maxY, external.maxY)
    }

    func testAllEightWidgetResizeDirectionsAnchorOppositeEdgesAndRespectLimits() {
        let bounds = CGRect(x: -800, y: -100, width: 1_200, height: 900)
        let start = CGRect(x: -500, y: 150, width: 300, height: 200)
        let translations: [DesktopWidgetResizeDirection: CGSize] = [
            .top: CGSize(width: 0, height: 40), .bottom: CGSize(width: 0, height: -40),
            .left: CGSize(width: -40, height: 0), .right: CGSize(width: 40, height: 0),
            .topLeft: CGSize(width: -40, height: 40), .topRight: CGSize(width: 40, height: 40),
            .bottomLeft: CGSize(width: -40, height: -40), .bottomRight: CGSize(width: 40, height: -40)
        ]
        for direction in DesktopWidgetResizeDirection.allCases {
            let result = DesktopWidgetInteractionMath.resized(start, by: translations[direction]!, direction: direction, within: bounds)
            XCTAssertGreaterThan(result.width, 0, "\(direction)")
            XCTAssertGreaterThan(result.height, 0, "\(direction)")
            if [.left, .topLeft, .bottomLeft].contains(direction) { XCTAssertEqual(result.maxX, start.maxX, accuracy: 0.001) }
            if [.right, .topRight, .bottomRight].contains(direction) { XCTAssertEqual(result.minX, start.minX, accuracy: 0.001) }
            if [.bottom, .bottomLeft, .bottomRight].contains(direction) { XCTAssertEqual(result.maxY, start.maxY, accuracy: 0.001) }
            if [.top, .topLeft, .topRight].contains(direction) { XCTAssertEqual(result.minY, start.minY, accuracy: 0.001) }
        }

        let minimum = DesktopWidgetInteractionMath.resized(start, by: CGSize(width: 9_000, height: -9_000), direction: .bottomRight, within: bounds)
        XCTAssertGreaterThanOrEqual(minimum.width, 180)
        XCTAssertGreaterThanOrEqual(minimum.height, 120)
        XCTAssertLessThanOrEqual(minimum.maxX, bounds.maxX)
        XCTAssertGreaterThanOrEqual(minimum.minY, bounds.minY)
        XCTAssertEqual(minimum.minX, start.minX, accuracy: 0.001)
        XCTAssertEqual(minimum.maxY, start.maxY, accuracy: 0.001)

        let maximum = DesktopWidgetInteractionMath.resized(start, by: CGSize(width: -9_000, height: 9_000), direction: .topLeft,
                                                            within: bounds, maximum: CGSize(width: 420, height: 360))
        XCTAssertLessThanOrEqual(maximum.width, 420)
        XCTAssertLessThanOrEqual(maximum.height, 360)
        XCTAssertEqual(maximum.maxX, start.maxX, accuracy: 0.001)
        XCTAssertEqual(maximum.minY, start.minY, accuracy: 0.001)
    }

    @MainActor
    func testInteractiveWidgetGeometryPersistsOnceAndRestoresOnAnotherDisplay() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("StudioWidgetGeometry-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DesktopWidgetDocumentStore(fileURL: root.appendingPathComponent("scenes.json"))
        let manager = DesktopWidgetManager(store: store)
        manager.createScene(named: "Geometry Test")
        let originalDisplay = UUID().uuidString
        manager.add(.clockDate, on: originalDisplay)
        let widget = try XCTUnwrap(manager.activeScene?.widgets.first)
        let newDisplay = UUID().uuidString
        let destination = CGRect(x: -1_280, y: -80, width: 1_280, height: 900)
        let frame = CGRect(x: -1_050, y: 220, width: 400, height: 240)

        manager.persistInteractiveGeometry(widget.id, frame: frame, displayFrame: destination, displayID: newDisplay, snapToGrid: false)
        let saved = try XCTUnwrap(store.load().scenes.first?.widgets.first)
        XCTAssertEqual(saved.displayID, newDisplay)
        XCTAssertEqual(saved.x, 230.0 / 1_280.0, accuracy: 0.0001)
        XCTAssertEqual(saved.y, 300.0 / 900.0, accuracy: 0.0001)
        XCTAssertEqual(saved.width, 400.0 / 1_280.0, accuracy: 0.0001)
        XCTAssertEqual(saved.height, 240.0 / 900.0, accuracy: 0.0001)

        let relaunched = DesktopWidgetManager(store: store)
        let restored = try XCTUnwrap(relaunched.widget(widget.id))
        XCTAssertEqual(restored, saved)
    }

    func testFirstPartyScenePackagesValidateAndReferenceSupportedWidgets() throws {
        let packages = DesktopScenePackage.firstParty
        XCTAssertEqual(packages.map(\.id), ["cosmic-observatory", "abyss", "neo-tokyo", "solstice", "command-centre"])
        for package in packages {
            XCTAssertEqual(try package.validated(), package)
            XCTAssertEqual(try JSONDecoder().decode(DesktopScenePackage.self, from: JSONEncoder().encode(package)), package)
            XCTAssertFalse(package.widgets.isEmpty)
            XCTAssertTrue(package.widgets.allSatisfy { DesktopWidgetKind.desktopRuntimeAvailable.contains($0.kind) })
        }
        let observatory = try XCTUnwrap(packages.first { $0.id == "cosmic-observatory" })
        XCTAssertEqual(observatory.widgets.first { $0.kind == .worldClock }?.displayRole, .externalDisplays)
        let legacyPreset = Data(#"{"kind":"clockDate","x":0.05,"y":0.06,"width":0.25,"height":0.2}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(DesktopScenePackage.WidgetPreset.self, from: legacyPreset).displayRole, .primary)
        var invalid = packages[0]
        invalid.performanceProfile = "unbounded"
        XCTAssertThrowsError(try invalid.validated())
    }

    func testCustomSceneExportsToValidatedPortablePackageWithStableWallpaperAndDisplayRoles() throws {
        let primaryID = UUID().uuidString
        let externalID = UUID().uuidString
        let wallpaperID = UUID()
        let scene = DesktopScene(id: UUID(), name: "Evening Observatory", wallpaperAssignments: [
            primaryID: wallpaperID, externalID: wallpaperID
        ], widgets: [
            DesktopWidgetInstance(id: UUID(), kind: .clockDate, displayID: primaryID,
                                  x: 0.05, y: 0.06, width: 0.25, height: 0.20,
                                  isLocked: true, groupID: nil, configuration: [:]),
            DesktopWidgetInstance(id: UUID(), kind: .weather, displayID: externalID,
                                  x: 0.72, y: 0.32, width: 0.23, height: 0.27,
                                  isLocked: false, groupID: nil, configuration: ["place": "Reykjavik"])
        ], themeTokens: ["accent": "#A1AA8D"], performanceProfile: "efficient")
        let displays = [DesktopSceneDisplayTarget(id: primaryID, isPrimary: true, isBuiltIn: true),
                        DesktopSceneDisplayTarget(id: externalID, isPrimary: false)]

        let package = try DesktopScenePackageExporter.makePackage(from: scene, displays: displays,
                                                                   wallpaperContentIDs: [wallpaperID: "nasa-black-hole-pair-simulation"])
        XCTAssertEqual(try package.validated(), package)
        XCTAssertEqual(package.name, scene.name)
        XCTAssertEqual(package.wallpaperContentID, "nasa-black-hole-pair-simulation")
        XCTAssertEqual(package.performanceProfile, "efficient")
        XCTAssertEqual(package.themeTokens, scene.themeTokens)
        XCTAssertEqual(package.widgets.map(\.displayRole), [.primary, .externalDisplays])
        XCTAssertEqual(package.widgets.map(\.configuration), [[:], ["place": "Reykjavik"]])
        let data = try JSONEncoder().encode(package)
        XCTAssertEqual(try JSONDecoder().decode(DesktopScenePackage.self, from: data).validated(), package)
    }

    func testCustomSceneExportRejectsUnrepresentableDisplayAndWallpaperAssignments() throws {
        let primaryID = UUID().uuidString
        let firstExternalID = UUID().uuidString
        let secondExternalID = UUID().uuidString
        let scene = DesktopScene(id: UUID(), name: "Mixed Displays", wallpaperAssignments: [:], widgets: [])
        let displays = [DesktopSceneDisplayTarget(id: primaryID, isPrimary: true, isBuiltIn: true),
                        DesktopSceneDisplayTarget(id: firstExternalID, isPrimary: false),
                        DesktopSceneDisplayTarget(id: secondExternalID, isPrimary: false)]
        XCTAssertThrowsError(try DesktopScenePackageExporter.makePackage(from: scene, displays: displays,
                                                                          wallpaperContentIDs: [:])) { error in
            XCTAssertEqual(error as? DesktopScenePackageExportError, .multipleDisplaysOfSameRole)
        }

        let externalID = UUID().uuidString
        let firstWallpaper = UUID()
        let secondWallpaper = UUID()
        let twoWallpaperScene = DesktopScene(id: UUID(), name: "Dual Wallpaper", wallpaperAssignments: [
            primaryID: firstWallpaper, externalID: secondWallpaper
        ], widgets: [])
        let twoDisplayTopology = [DesktopSceneDisplayTarget(id: primaryID, isPrimary: true, isBuiltIn: true),
                                  DesktopSceneDisplayTarget(id: externalID, isPrimary: false)]
        XCTAssertThrowsError(try DesktopScenePackageExporter.makePackage(
            from: twoWallpaperScene, displays: twoDisplayTopology,
            wallpaperContentIDs: [firstWallpaper: "nasa-black-hole-pair-simulation", secondWallpaper: "noaa-crossota-jellyfish"]
        )) { error in
            XCTAssertEqual(error as? DesktopScenePackageExportError, .differentWallpapersPerDisplay)
        }

        let partialAssignmentScene = DesktopScene(id: UUID(), name: "Partial Assignment", wallpaperAssignments: [
            primaryID: firstWallpaper
        ], widgets: [])
        XCTAssertThrowsError(try DesktopScenePackageExporter.makePackage(
            from: partialAssignmentScene, displays: twoDisplayTopology,
            wallpaperContentIDs: [firstWallpaper: "nasa-black-hole-pair-simulation"]
        )) { error in
            XCTAssertEqual(error as? DesktopScenePackageExportError, .incompleteWallpaperAssignments)
        }
    }

    @MainActor
    func testScenePackageInstallationPersistsLayoutAndWallpaperFallback() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("StudioScenePackage-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let manager = DesktopWidgetManager(store: DesktopWidgetDocumentStore(fileURL: root.appendingPathComponent("scenes.json")))
        let displayID = UUID().uuidString
        let externalDisplayID = UUID().uuidString
        let displays = [DesktopSceneDisplayTarget(id: displayID, isPrimary: true, isBuiltIn: true),
                        DesktopSceneDisplayTarget(id: externalDisplayID, isPrimary: false)]
        let package = try XCTUnwrap(DesktopScenePackage.firstParty.first { $0.id == "abyss" })

        let scene = try XCTUnwrap(manager.install(package, on: displays, wallpaperID: nil))
        XCTAssertEqual(scene.packageID, package.id)
        XCTAssertEqual(scene.preferredWallpaperContentID, package.wallpaperContentID)
        XCTAssertEqual(scene.performanceProfile, "efficient")
        XCTAssertEqual(manager.systemMetrics.performanceProfile, .efficient)
        XCTAssertEqual(scene.widgets.map(\.kind), [.clockDate, .photoFrame, .audioVisualiser, .nowPlaying])
        XCTAssertEqual(scene.widgets.first { $0.kind == .clockDate }?.displayID, displayID)
        XCTAssertEqual(scene.widgets.first { $0.kind == .nowPlaying }?.displayID, externalDisplayID)
        XCTAssertTrue(manager.sceneNotice?.contains("current wallpaper is unchanged") == true)
        XCTAssertEqual(try manager.document.validated(), manager.document)
        XCTAssertEqual(manager.activeScene, scene)
        let stored = try DesktopWidgetDocumentStore(fileURL: root.appendingPathComponent("scenes.json")).load()
        XCTAssertEqual(manager.document, stored)
        manager.setPerformanceProfile(.maximum)
        XCTAssertEqual(manager.activeScene?.performanceProfile, "maximum")
        XCTAssertEqual(manager.systemMetrics.performanceProfile, .maximum)

        let assignedWallpaperID = UUID()
        let secondScene = try XCTUnwrap(manager.install(package, on: displays, wallpaperID: assignedWallpaperID))
        XCTAssertEqual(secondScene.wallpaperAssignments[displayID], assignedWallpaperID)
        XCTAssertEqual(secondScene.wallpaperAssignments[externalDisplayID], assignedWallpaperID)
        XCTAssertEqual(secondScene.name, "Abyss (2)")
        XCTAssertNil(manager.install(package, on: [], wallpaperID: nil))
        XCTAssertNil(manager.install(package, on: [displays[0], displays[0]], wallpaperID: nil))
        XCTAssertEqual(manager.document.scenes.count, 2)
    }

    @MainActor
    func testSceneWithoutWallpaperDoesNotCreateMissingAssetAssignment() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("StudioSceneWithoutWallpaper-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let manager = DesktopWidgetManager(store: DesktopWidgetDocumentStore(fileURL: root.appendingPathComponent("scenes.json")))
        let displayID = UUID().uuidString
        let target = DesktopSceneDisplayTarget(id: displayID, isPrimary: true, isBuiltIn: true)
        let sourceScene = DesktopScene(id: UUID(), name: "Widgets Only", wallpaperAssignments: [:], widgets: [])
        var package = try DesktopScenePackageExporter.makePackage(from: sourceScene, displays: [target], wallpaperContentIDs: [:])
        XCTAssertEqual(package.wallpaperContentID, DesktopScenePackage.unassignedWallpaperContentID)
        XCTAssertNil(package.resolvedWallpaperContentID)

        package.name = "Widgets Only Preset"
        let installed = try XCTUnwrap(manager.install(package, on: [target], wallpaperID: nil))
        XCTAssertNil(installed.preferredWallpaperContentID)
        XCTAssertTrue(manager.sceneNotice?.contains("without a wallpaper assignment") == true)
    }

    @MainActor
    func testSaveAsSceneCopiesLayoutAndWallpaperWithFreshWidgetIDs() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("StudioSceneSaveAs-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DesktopWidgetDocumentStore(fileURL: root.appendingPathComponent("scenes.json"))
        let manager = DesktopWidgetManager(store: store)
        let displayID = UUID().uuidString
        let target = DesktopSceneDisplayTarget(id: displayID, isPrimary: true, isBuiltIn: true)
        let wallpaperID = UUID()
        let original = try XCTUnwrap(manager.install(DesktopScenePackage.firstParty[1], on: [target], wallpaperID: wallpaperID))

        let copy = try XCTUnwrap(manager.saveActiveSceneAs(named: "Abyss, tuned"))
        XCTAssertNotEqual(copy.id, original.id)
        XCTAssertEqual(copy.name, "Abyss, tuned")
        XCTAssertNil(copy.packageID)
        XCTAssertEqual(copy.wallpaperAssignments, original.wallpaperAssignments)
        XCTAssertEqual(copy.themeTokens, original.themeTokens)
        XCTAssertEqual(copy.performanceProfile, original.performanceProfile)
        XCTAssertEqual(copy.widgets.map(\.kind), original.widgets.map(\.kind))
        XCTAssertEqual(copy.widgets.map(\.x), original.widgets.map(\.x))
        XCTAssertTrue(Set(copy.widgets.map(\.id)).isDisjoint(with: Set(original.widgets.map(\.id))))
        XCTAssertEqual(try store.load().activeSceneID, copy.id)

        let restored = try XCTUnwrap(manager.activateScene(original.id))
        XCTAssertEqual(restored.id, original.id)
        XCTAssertEqual(try store.load().activeSceneID, original.id)
    }

    func testDesktopTaskItemConfigurationEncodesChecklistWithoutLoss() throws {
        let tasks = [
            DesktopTaskItem(id: UUID(), title: "Review the Scene", isComplete: true),
            DesktopTaskItem(id: UUID(), title: "Plan tomorrow", isComplete: false)
        ]
        let encoded = try JSONEncoder().encode(tasks)
        XCTAssertEqual(try JSONDecoder().decode([DesktopTaskItem].self, from: encoded), tasks)
    }

    func testDesktopLaunchItemStoresStableBundleIdentity() throws {
        let launchItem = DesktopLaunchItem(id: UUID(), name: "Safari", bundleIdentifier: "com.apple.Safari")
        XCTAssertEqual(try JSONDecoder().decode(DesktopLaunchItem.self, from: JSONEncoder().encode(launchItem)), launchItem)
    }

    func testSunMoonCalculatorProducesEquatorialEquinoxTimesAndRejectsInvalidCoordinates() throws {
        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.timeZone = TimeZone(secondsFromGMT: 0)
        components.year = 2026
        components.month = 3
        components.day = 20
        components.hour = 12
        let date = try XCTUnwrap(components.date)
        let snapshot = try XCTUnwrap(DesktopSunMoonCalculator.snapshot(for: date, latitude: 0, longitude: 0, timeZone: TimeZone(secondsFromGMT: 0)!))
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(secondsFromGMT: 0)!
        let sunrise = try XCTUnwrap(snapshot.sunrise)
        let sunset = try XCTUnwrap(snapshot.sunset)
        let sunriseHour = Double(utc.component(.hour, from: sunrise)) + Double(utc.component(.minute, from: sunrise)) / 60
        let sunsetHour = Double(utc.component(.hour, from: sunset)) + Double(utc.component(.minute, from: sunset)) / 60
        XCTAssertEqual(sunriseHour, 6, accuracy: 0.5)
        XCTAssertEqual(sunsetHour, 18, accuracy: 0.5)
        XCTAssertTrue((0...1).contains(snapshot.lunarIllumination))
        XCTAssertNil(DesktopSunMoonCalculator.snapshot(for: date, latitude: 91, longitude: 0, timeZone: .current))

        let nearNewMoon = Date(timeIntervalSince1970: 947_182_440) // 2000-01-06 18:14 UTC
        let lunar = try XCTUnwrap(DesktopSunMoonCalculator.snapshot(for: nearNewMoon, latitude: 0, longitude: 0, timeZone: TimeZone(secondsFromGMT: 0)!))
        XCTAssertLessThan(lunar.lunarIllumination, 0.02)
        XCTAssertEqual(lunar.lunarPhase, "New Moon")

        var polarDateComponents = DateComponents()
        polarDateComponents.calendar = Calendar(identifier: .gregorian)
        polarDateComponents.timeZone = TimeZone(secondsFromGMT: 0)
        polarDateComponents.year = 2026
        polarDateComponents.month = 6
        polarDateComponents.day = 21
        polarDateComponents.hour = 12
        let polarDate = try XCTUnwrap(polarDateComponents.date)
        let polar = try XCTUnwrap(DesktopSunMoonCalculator.snapshot(for: polarDate, latitude: 89, longitude: 0, timeZone: TimeZone(secondsFromGMT: 0)!))
        XCTAssertNil(polar.sunrise)
        XCTAssertNil(polar.sunset)
    }

    func testDeveloperStatusParsesBranchAndTrackedChangeCount() throws {
        let clean = try XCTUnwrap(DesktopGitStatusSnapshot.parse("## feature/example...origin/feature/example [ahead 2]\n"))
        XCTAssertEqual(clean.branch, "feature/example")
        XCTAssertEqual(clean.changedFiles, 0)
        XCTAssertTrue(clean.isClean)

        let changed = try XCTUnwrap(DesktopGitStatusSnapshot.parse("## main\n M Sources/App.swift\nA  Tests/WidgetTests.swift\n"))
        XCTAssertEqual(changed.branch, "main")
        XCTAssertEqual(changed.changedFiles, 2)
        XCTAssertFalse(changed.isClean)
        XCTAssertNil(DesktopGitStatusSnapshot.parse("fatal: not a git repository"))
    }

    func testDeveloperStatusReadsOnlyTrackedChangesFromBookmarkedRepository() throws {
        let repository = FileManager.default.temporaryDirectory.appendingPathComponent("StudioGitStatus-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: repository, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: repository) }
        func git(_ arguments: [String]) throws {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            XCTAssertEqual(process.terminationStatus, 0)
        }
        try git(["init", "--initial-branch=main", repository.path])
        try git(["-C", repository.path, "config", "user.name", "Studio Tests"])
        try git(["-C", repository.path, "config", "user.email", "studio-tests@example.invalid"])
        let trackedFile = repository.appendingPathComponent("tracked.txt")
        try Data("before".utf8).write(to: trackedFile)
        try git(["-C", repository.path, "add", "tracked.txt"])
        try git(["-C", repository.path, "commit", "-m", "fixture"])
        try Data("after".utf8).write(to: trackedFile)
        try Data("untracked".utf8).write(to: repository.appendingPathComponent("untracked.txt"))

        let bookmark = try repository.bookmarkData(options: .withSecurityScope)
        let snapshot = DesktopGitStatusReader.read(bookmarkData: bookmark)
        XCTAssertNil(snapshot.error)
        XCTAssertEqual(snapshot.branch, "main")
        XCTAssertEqual(snapshot.changedFiles, 1)
    }

    func testWeatherRequestRoundsCoordinatesAndIncludesMaintainerIdentity() throws {
        let request = try XCTUnwrap(DesktopWeatherRequest.make(configuration: ["locationName": "Oslo", "latitude": "59.9139", "longitude": "10.7522"],
                                                               contactEmail: "weather@example.invalid"))
        XCTAssertEqual(request.latitude, 59.91, accuracy: 0.0001)
        XCTAssertEqual(request.longitude, 10.75, accuracy: 0.0001)
        XCTAssertEqual(request.locationKey, "59.91,10.75")
        XCTAssertTrue(request.userAgent.contains("weather@example.invalid"))
        XCTAssertNil(DesktopWeatherRequest.make(configuration: ["latitude": "91", "longitude": "0"], contactEmail: "weather@example.invalid"))
        XCTAssertNil(DesktopWeatherRequest.make(configuration: ["latitude": "0", "longitude": "0"], contactEmail: "not-an-email"))
    }

    func testWeatherForecastParserHandlesOptionalPeriodsAndCurrentConditions() throws {
        let json = #"{"properties":{"timeseries":[{"time":"2026-11-29T02:00:00Z","data":{"instant":{"details":{"air_temperature":4.5,"apparent_air_temperature":1.2,"wind_speed":3.1,"relative_humidity":77.0}},"next_6_hours":{"summary":{"symbol_code":"cloudy"},"details":{"precipitation_amount":0.4,"probability_of_precipitation":35.0}}}}]}}"#
        let now = ISO8601DateFormatter().date(from: "2026-11-29T01:30:00Z")!
        let forecast = try DesktopWeatherForecast.parse(Data(json.utf8), now: now)
        XCTAssertEqual(forecast.temperatureCelsius, 4.5)
        XCTAssertEqual(forecast.apparentTemperatureCelsius, 1.2)
        XCTAssertEqual(forecast.windSpeedMetersPerSecond, 3.1)
        XCTAssertEqual(forecast.relativeHumidityPercent, 77)
        XCTAssertEqual(forecast.precipitationMillimeters, 0.4)
        XCTAssertEqual(forecast.precipitationProbabilityPercent, 35)
        XCTAssertEqual(forecast.symbolCode, "cloudy")
    }

    func testWeatherCacheKeepsAtMostThirtyTwoLocations() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("StudioWeatherCacheLimit-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DesktopWeatherCacheStore(root: root)
        let forecast = DesktopWeatherForecast(time: .now, temperatureCelsius: 10, apparentTemperatureCelsius: nil,
                                              windSpeedMetersPerSecond: nil, relativeHumidityPercent: nil,
                                              precipitationMillimeters: nil, precipitationProbabilityPercent: nil, symbolCode: nil)
        for index in 0..<40 {
            let entry = DesktopWeatherCacheEntry(forecast: forecast, fetchedAt: .now, lastModified: nil, refreshAfter: .now.addingTimeInterval(10_800))
            try store.save(entry, for: "location-\(index)")
        }
        let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 32)
    }

    @MainActor
    func testWeatherSamplerDoesNotRequestNetworkBeforeTermsAcceptance() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("StudioWeatherCache-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let sampler = DesktopWeatherSampler(cache: DesktopWeatherCacheStore(root: root))
        let widgetID = UUID()
        let request = DesktopWeatherRequest(locationName: "Test", latitude: 1, longitude: 2, contactEmail: "owner@example.invalid")
        sampler.configure(widgetID: widgetID, request: request, acceptedTerms: false)
        XCTAssertEqual(sampler.states[widgetID], .unavailable("Read and accept the MET Norway API terms before enabling weather."))
        sampler.stop()
    }

    @MainActor
    func testSharedSystemMetricCalculationsHandleCounterReset() {
        XCTAssertEqual(try XCTUnwrap(DesktopSystemMetricsSampler.utilization(previous: [10, 10, 80, 0], current: [20, 30, 150, 0])), 30, accuracy: 0.001)
        XCTAssertNil(DesktopSystemMetricsSampler.utilization(previous: [100, 100, 100, 0], current: [110, 110, 90, 0]))
        XCTAssertEqual(try XCTUnwrap(DesktopSystemMetricsSampler.byteRate(previous: 100, current: 350, seconds: 5)), 50)
        XCTAssertNil(DesktopSystemMetricsSampler.byteRate(previous: 350, current: 100, seconds: 5))
    }

    @MainActor
    func testSharedSystemMetricPolicyAdaptsToSceneAndSystemConditions() {
        let nominal = ProcessInfo.ThermalState.nominal
        XCTAssertEqual(DesktopSystemMetricsSampler.effectiveSampleInterval(profile: .automatic, lowPowerMode: false, thermalState: nominal, memoryPressure: .normal), 5)
        XCTAssertEqual(DesktopSystemMetricsSampler.effectiveSampleInterval(profile: .efficient, lowPowerMode: false, thermalState: nominal, memoryPressure: .normal), 15)
        XCTAssertEqual(DesktopSystemMetricsSampler.effectiveSampleInterval(profile: .maximum, lowPowerMode: false, thermalState: nominal, memoryPressure: .normal), 2)
        XCTAssertEqual(DesktopSystemMetricsSampler.effectiveSampleInterval(profile: .maximum, lowPowerMode: true, thermalState: nominal, memoryPressure: .normal), 15)
        XCTAssertEqual(DesktopSystemMetricsSampler.effectiveSampleInterval(profile: .efficient, lowPowerMode: false, thermalState: .serious, memoryPressure: .normal), 30)
        XCTAssertEqual(DesktopSystemMetricsSampler.effectiveSampleInterval(profile: .maximum, lowPowerMode: false, thermalState: nominal, memoryPressure: .critical), 60)
    }

    @MainActor
    func testMemoryPressureMonitoringExistsOnlyWhileSystemMetricsAreNeeded() {
        let sampler = DesktopSystemMetricsSampler()
        let widgetID = UUID()
        XCTAssertFalse(sampler.isMonitoringMemoryPressure)
        sampler.acquire(widgetID)
        XCTAssertTrue(sampler.isMonitoringMemoryPressure)
        sampler.release(widgetID)
        XCTAssertFalse(sampler.isMonitoringMemoryPressure)
    }

    @MainActor
    func testSystemMetricsSamplerReadsMemoryWhileAWidgetIsVisible() async throws {
        let sampler = DesktopSystemMetricsSampler()
        let widgetID = UUID()
        sampler.acquire(widgetID)
        defer { sampler.release(widgetID) }
        try await Task.sleep(for: .seconds(6))
        guard let activeMemory = sampler.snapshot.activeMemoryBytes else {
            throw XCTSkip("The host does not expose Mach VM memory statistics to this test process.")
        }
        XCTAssertGreaterThan(activeMemory, 0)
        XCTAssertEqual(sampler.snapshot.physicalMemoryBytes, ProcessInfo.processInfo.physicalMemory)
    }

    @MainActor
    func testDesktopWidgetManagerPersistsOnlyImplementedKinds() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("StudioWidgetManager-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DesktopWidgetDocumentStore(fileURL: root.appendingPathComponent("scenes.json"))
        let manager = DesktopWidgetManager(store: store)

        let displayID = UUID().uuidString
        manager.add(.clockDate, on: displayID)
        manager.add(.tasks, on: displayID)
        manager.add(.appLauncher, on: displayID)
        manager.add(.sunMoon, on: displayID)
        manager.add(.developerStatus, on: displayID)
        manager.add(.weather, on: displayID)
        manager.add(.nowPlaying, on: displayID)
        manager.add(.audioVisualiser, on: displayID)
        XCTAssertEqual(manager.activeScene?.widgets.map(\.kind), [.clockDate, .tasks, .appLauncher, .sunMoon, .developerStatus, .weather, .nowPlaying, .audioVisualiser])
        let id = try XCTUnwrap(manager.activeScene?.widgets.first?.id)
        let taskID = try XCTUnwrap(manager.activeScene?.widgets.first(where: { $0.kind == .tasks })?.id)
        let launcherID = try XCTUnwrap(manager.activeScene?.widgets.first(where: { $0.kind == .appLauncher })?.id)
        let sunMoonID = try XCTUnwrap(manager.activeScene?.widgets.first(where: { $0.kind == .sunMoon })?.id)
        let devStatusID = try XCTUnwrap(manager.activeScene?.widgets.first(where: { $0.kind == .developerStatus })?.id)
        let weatherID = try XCTUnwrap(manager.activeScene?.widgets.first(where: { $0.kind == .weather })?.id)
        let nowPlayingID = try XCTUnwrap(manager.activeScene?.widgets.first(where: { $0.kind == .nowPlaying })?.id)
        let audioVisualizerID = try XCTUnwrap(manager.activeScene?.widgets.first(where: { $0.kind == .audioVisualiser })?.id)
        manager.alignWidget(audioVisualizerID, to: .right)
        let alignedAudioWidget = try XCTUnwrap(manager.widget(audioVisualizerID))
        XCTAssertEqual(alignedAudioWidget.x + alignedAudioWidget.width, 1, accuracy: 0.0001)
        XCTAssertEqual(try store.load().scenes.first?.widgets.first(where: { $0.id == audioVisualizerID })?.x,
                       alignedAudioWidget.x)
        manager.remove(id)
        manager.remove(taskID)
        manager.remove(launcherID)
        manager.remove(sunMoonID)
        manager.remove(devStatusID)
        manager.remove(weatherID)
        manager.remove(nowPlayingID)
        manager.remove(audioVisualizerID)
        XCTAssertTrue(try store.load().scenes.first?.widgets.isEmpty == true)
    }

    @MainActor
    func testWidgetWindowRequestsAreDeduplicatedAndReleasedAcrossLifecycle() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("StudioWidgetWindowRequests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let manager = DesktopWidgetManager(store: DesktopWidgetDocumentStore(fileURL: root.appendingPathComponent("scenes.json")))
        manager.add(.clockDate, on: UUID().uuidString)
        let widget = try XCTUnwrap(manager.activeScene?.widgets.first)

        XCTAssertTrue(manager.requestWindow(widget.id))
        XCTAssertFalse(manager.requestWindow(widget.id))
        XCTAssertTrue(manager.isWindowOpen(widget.id))
        manager.windowAppeared(widget)
        XCTAssertFalse(manager.requestWindow(widget.id))
        manager.windowDisappeared(widget.id)
        XCTAssertFalse(manager.isWindowOpen(widget.id))
        XCTAssertTrue(manager.requestWindow(widget.id))
        manager.cancelWindowRequest(widget.id)
        XCTAssertFalse(manager.isWindowOpen(widget.id))
    }

    @MainActor
    func testAllFirstPartyScenesInstallAndSwitchWithMissingWallpaperFallback() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("StudioFirstPartySceneInstall-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DesktopWidgetDocumentStore(fileURL: root.appendingPathComponent("scenes.json"))
        let manager = DesktopWidgetManager(store: store)
        let display = DesktopSceneDisplayTarget(id: UUID().uuidString, isPrimary: true, isBuiltIn: true)
        var installed: [DesktopScene] = []

        for package in DesktopScenePackage.firstParty {
            let scene = try XCTUnwrap(manager.install(package, on: [display], wallpaperID: nil))
            XCTAssertEqual(scene.packageID, package.id)
            XCTAssertEqual(scene.preferredWallpaperContentID, package.resolvedWallpaperContentID)
            XCTAssertTrue(scene.wallpaperAssignments.isEmpty)
            XCTAssertEqual(scene.widgets.map(\.kind), package.widgets.map(\.kind))
            XCTAssertEqual(scene.themeTokens, package.themeTokens)
            XCTAssertEqual(scene.performanceProfile, package.performanceProfile)
            XCTAssertEqual(manager.activeScene?.id, scene.id)
            installed.append(scene)
        }

        for scene in installed {
            XCTAssertEqual(manager.activateScene(scene.id)?.id, scene.id)
            XCTAssertEqual(try store.load().activeSceneID, scene.id)
        }
        XCTAssertTrue(manager.sceneNotice?.contains("current wallpaper is unchanged") == true)
    }

    @MainActor
    func testAddingTwentyWidgetsPlacesThemWithoutOverlapAndRejectsOverflow() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("StudioWidgetGrid-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = DesktopWidgetDocumentStore(fileURL: root.appendingPathComponent("scenes.json"))
        let manager = DesktopWidgetManager(store: store)
        let displayID = UUID().uuidString

        for kind in DesktopWidgetKind.allCases {
            manager.add(kind, on: displayID)
        }

        let widgets = try XCTUnwrap(manager.activeScene?.widgets)
        XCTAssertEqual(widgets.count, DesktopWidgetKind.allCases.count)
        for widget in widgets {
            XCTAssertGreaterThanOrEqual(widget.x, 0.03)
            XCTAssertGreaterThanOrEqual(widget.y, 0.03)
            XCTAssertLessThanOrEqual(widget.x + widget.width, 0.97)
            XCTAssertLessThanOrEqual(widget.y + widget.height, 0.97)
        }
        for firstIndex in widgets.indices {
            for secondIndex in widgets.indices where secondIndex > firstIndex {
                let first = CGRect(x: widgets[firstIndex].x, y: widgets[firstIndex].y,
                                   width: widgets[firstIndex].width, height: widgets[firstIndex].height)
                let second = CGRect(x: widgets[secondIndex].x, y: widgets[secondIndex].y,
                                    width: widgets[secondIndex].width, height: widgets[secondIndex].height)
                XCTAssertFalse(first.intersects(second), "Default widget placements must not overlap")
            }
        }

        manager.add(.clockDate, on: displayID)
        XCTAssertEqual(manager.activeScene?.widgets.count, widgets.count)
        XCTAssertNotNil(manager.sceneNotice)
    }

    func testDesktopAudioLevelMeterNormalizesSilenceAndClampsInput() {
        XCTAssertEqual(DesktopAudioLevelMeter.normalizedLevel(rms: 0), 0)
        XCTAssertEqual(DesktopAudioLevelMeter.normalizedLevel(rms: .nan), 0)
        XCTAssertEqual(DesktopAudioLevelMeter.normalizedLevel(rms: 0.001), 0, accuracy: 0.0001)
        XCTAssertEqual(DesktopAudioLevelMeter.normalizedLevel(rms: 1), 1, accuracy: 0.0001)
        XCTAssertEqual(DesktopAudioLevelMeter.normalizedLevel(rms: 2), 1, accuracy: 0.0001)
    }

    func testWallpaperRoundTripCodable() throws {
        let item = Wallpaper(id: UUID(), name: "Example", filename: "sample.png", posterFilename: "sample.jpg", kind: "Still", width: 1200, height: 800, duration: nil, category: "All", contentHash: "hash", addedAt: Date(timeIntervalSince1970: 100), sourceContentID: "catalogue:example")
        let decoded = try JSONDecoder().decode(Wallpaper.self, from: JSONEncoder().encode(item))
        XCTAssertEqual(decoded, item)
        let legacy = Data("{\"id\":\"\(item.id.uuidString)\",\"name\":\"Old\",\"filename\":\"old.jpg\",\"kind\":\"Still\",\"width\":1,\"height\":1,\"category\":\"All\",\"addedAt\":0}".utf8)
        XCTAssertFalse(try JSONDecoder().decode(Wallpaper.self, from: legacy).isFavorite)
    }

    func testHEICPrimaryImageSelectionUsesOnlyAValidDeclaredIndex() {
        XCTAssertEqual(ImageSourcePrimaryIndex.resolve(imageCount: 3, properties: [kCGImagePropertyPrimaryImage: 2]), 2)
        XCTAssertEqual(ImageSourcePrimaryIndex.resolve(imageCount: 3, properties: [kCGImagePropertyPrimaryImage: 9]), 0)
        XCTAssertEqual(ImageSourcePrimaryIndex.resolve(imageCount: 3, properties: [:]), 0)
        XCTAssertEqual(ImageSourcePrimaryIndex.resolve(imageCount: 0, properties: [kCGImagePropertyPrimaryImage: 0]), 0)
    }

    @MainActor
    func testPosterCacheEstimatesDecodedImageCostAndCapsEntries() {
        XCTAssertEqual(PosterImageCache.estimatedMemoryCost(pixelSizes: [(320, 180)], fallbackFileSize: 1_000), 320 * 180 * 4)
        XCTAssertEqual(PosterImageCache.estimatedMemoryCost(pixelSizes: [(100, 100), (50, 50)], fallbackFileSize: 1), 50_000)
        XCTAssertEqual(PosterImageCache.estimatedMemoryCost(pixelSizes: [], fallbackFileSize: 8_000), 8_000)
        XCTAssertEqual(PosterImageCache.estimatedMemoryCost(pixelSizes: [(100_000, 100_000)], fallbackFileSize: 1), PosterImageCache.estimatedCostLimit)
        XCTAssertEqual(PosterImageCache.countLimit, 32)
        XCTAssertEqual(PosterImageCache.estimatedCostLimit, 64 * 1_024 * 1_024)
        XCTAssertEqual(PosterImageCache.menuThumbnailCountLimit, 64)
        XCTAssertEqual(PosterImageCache.menuThumbnailCostLimit, 16 * 1_024 * 1_024)
    }

    @MainActor
    func testMenuThumbnailUsesImageIORepresentationAndSmallPixelBounds() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("StudioMenuThumbnail-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let imageURL = root.appendingPathComponent("still.png")
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/pWQAAAAASUVORK5CYII=")!
        try png.write(to: imageURL)
        let thumbnail = try XCTUnwrap(PosterImageCache.menuThumbnail(for: imageURL, maxPixelSize: 128))
        let cgImage = try XCTUnwrap(thumbnail.cgImage(forProposedRect: nil, context: nil, hints: nil))
        XCTAssertLessThanOrEqual(max(cgImage.width, cgImage.height), 128)
        XCTAssertNil(PosterImageCache.menuThumbnail(for: imageURL, maxPixelSize: 0))
    }

    func testPlaybackSessionKeySharesOnlySameOnAllAssignments() {
        let wallpaperID = UUID()
        let otherWallpaperID = UUID()
        let builtIn = WallpaperPlaybackSessionKey.make(wallpaperID: wallpaperID, displayID: "built-in", mode: .sameOnAll)
        let external = WallpaperPlaybackSessionKey.make(wallpaperID: wallpaperID, displayID: "external", mode: .sameOnAll)
        XCTAssertEqual(builtIn, external)
        XCTAssertNotEqual(builtIn,
                          WallpaperPlaybackSessionKey.make(wallpaperID: otherWallpaperID, displayID: "external", mode: .sameOnAll))

        let independentBuiltIn = WallpaperPlaybackSessionKey.make(wallpaperID: wallpaperID, displayID: "built-in", mode: .independent)
        let independentExternal = WallpaperPlaybackSessionKey.make(wallpaperID: wallpaperID, displayID: "external", mode: .independent)
        XCTAssertNotEqual(independentBuiltIn, independentExternal)
        XCTAssertEqual(independentBuiltIn,
                       WallpaperPlaybackSessionKey.make(wallpaperID: wallpaperID, displayID: "built-in", mode: .independent))
        XCTAssertNotEqual(independentBuiltIn,
                          WallpaperPlaybackSessionKey.make(wallpaperID: otherWallpaperID, displayID: "built-in", mode: .independent))
        XCTAssertNotEqual(builtIn, independentBuiltIn)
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

    func testDisplayIdentityResolutionRejectsAmbiguousFingerprints() throws {
        let first = DisplayAssignment(displayID: "display-1", fingerprint: "vendor:model:0:external", displayName: "Studio Display", wallpaperID: UUID(), lastKnownWidth: 1920, lastKnownHeight: 1080)
        let second = DisplayAssignment(displayID: "display-2", fingerprint: "vendor:model:0:external", displayName: "Studio Display", wallpaperID: UUID(), lastKnownWidth: 1920, lastKnownHeight: 1080)
        XCTAssertEqual(DisplayAssignmentResolver.resolve(displayID: "display-1", fingerprint: "different", assignments: [first.displayID: first, second.displayID: second]), first)
        XCTAssertNil(DisplayAssignmentResolver.resolve(displayID: "new-display", fingerprint: "vendor:model:0:external", assignments: [first.displayID: first, second.displayID: second]))
        XCTAssertEqual(DisplayAssignmentResolver.resolve(displayID: "new-display", fingerprint: "vendor:model:0:external", assignments: [first.displayID: first]), first)
    }

    func testDisplayAssignmentRebasePreservesPlaybackSettingsAndUpdatesIdentityGeometry() {
        let wallpaperID = UUID()
        let assignment = DisplayAssignment(displayID: "old-display-id", fingerprint: "vendor:model:serial-7",
                                           displayName: "External Monitor", wallpaperID: wallpaperID,
                                           lastKnownWidth: 1920, lastKnownHeight: 1080,
                                           isPaused: true, scaling: .fit, resumeWhileGloballyPaused: true)
        let migrated = assignment.rebased(displayID: "new-display-id", fingerprint: "vendor:model:serial-7",
                                          displayName: "External Monitor 2", width: 2560, height: 1440)
        XCTAssertEqual(migrated.displayID, "new-display-id")
        XCTAssertEqual(migrated.fingerprint, assignment.fingerprint)
        XCTAssertEqual(migrated.displayName, "External Monitor 2")
        XCTAssertEqual(migrated.lastKnownWidth, 2560)
        XCTAssertEqual(migrated.lastKnownHeight, 1440)
        XCTAssertEqual(migrated.wallpaperID, wallpaperID)
        XCTAssertTrue(migrated.isPaused)
        XCTAssertEqual(migrated.scaling, .fit)
        XCTAssertTrue(migrated.resumeWhileGloballyPaused)
    }

    @MainActor
    func testLibraryMigratesUniqueFingerprintAssignmentWhenWallpaperIsAppliedToReconnectedDisplay() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("StudioDisplayMigration-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        let source = base.appendingPathComponent("still.png")
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/pWQAAAAASUVORK5CYII=")!
        try png.write(to: source)
        let library = Library(root: base.appendingPathComponent("Media", isDirectory: true))
        try await library.importFile(source)
        let wallpaper = try XCTUnwrap(library.items.first)
        let old = DisplayAssignment(displayID: "old-display-id", fingerprint: "vendor:model:serial-7",
                                    displayName: "External Monitor", wallpaperID: wallpaper.id,
                                    lastKnownWidth: 1920, lastKnownHeight: 1080, isPaused: true, scaling: .fit)
        try library.saveDisplayAssignment(old, as: .independent)

        let newID = UUID().uuidString
        let displayData = try JSONSerialization.data(withJSONObject: [
            "id": newID, "fingerprint": old.fingerprint, "name": "External Monitor 2",
            "vendor": 1, "model": 2, "serial": 7, "isBuiltIn": false, "isPrimary": false,
            "frameX": 1512.0, "frameY": 0.0, "frameWidth": 2560.0, "frameHeight": 1440.0,
            "visibleX": 1512.0, "visibleY": 0.0, "visibleWidth": 2560.0, "visibleHeight": 1400.0,
            "backingScale": 2.0
        ])
        let display = try JSONDecoder().decode(StudioDisplay.self, from: displayData)
        XCTAssertEqual(library.assignment(for: display, connectedDisplays: [display]), old)

        try library.assign(wallpaper, to: display, connectedDisplays: [display])
        XCTAssertNil(library.displayAssignments[old.displayID])
        let migrated = try XCTUnwrap(library.displayAssignments[newID])
        XCTAssertEqual(migrated.wallpaperID, wallpaper.id)
        XCTAssertEqual(migrated.displayName, "External Monitor 2")
        XCTAssertEqual(migrated.lastKnownWidth, 2560)
        XCTAssertEqual(migrated.lastKnownHeight, 1440)
        XCTAssertTrue(migrated.isPaused)
        XCTAssertEqual(migrated.scaling, .fit)
    }

    func testLegacyDisplayAssignmentDecodesAsUnpaused() throws {
        let id = UUID()
        let data = Data("{\"displayID\":\"display-1\",\"fingerprint\":\"built-in:1\",\"displayName\":\"MacBook\",\"wallpaperID\":\"\(id.uuidString)\",\"lastKnownWidth\":1512,\"lastKnownHeight\":982}".utf8)
        let assignment = try JSONDecoder().decode(DisplayAssignment.self, from: data)
        XCTAssertFalse(assignment.isPaused)
    }

    func testLiveCatalogueHasFourteenPinnedExplicitSourceOnlyEntries() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Resources/live-wallpapers.json"))
        let catalogue = try XCTUnwrap(LiveWallpaperCatalogueDocument.decode(data))
        XCTAssertEqual(catalogue.manifestID, "studio.first-party.wallpapers")
        XCTAssertEqual(catalogue.manifestVersion, "1.0.0")
        XCTAssertEqual(catalogue.items.count, 14)
        XCTAssertEqual(Set(catalogue.items.map(\.id)).count, catalogue.items.count)
        XCTAssertTrue(catalogue.items.allSatisfy { $0.isSafeSource && $0.mediaStatus == "source-listed-not-downloaded" })
        XCTAssertTrue(catalogue.items.allSatisfy { item in
            guard let sha256 = item.sha256 else { return false }
            return sha256.count == 64 && sha256.allSatisfy { $0.isHexDigit }
        })
        XCTAssertTrue(catalogue.items.allSatisfy { $0.attributionRecord.contentID == $0.id })
        XCTAssertTrue(catalogue.items.allSatisfy { $0.version == "1.0.0" && $0.mediaType == "video" && $0.compatibility.playbackAPI == "AVFoundation" && $0.publicationState == "catalogue-only" })
        XCTAssertFalse(catalogue.items.contains { $0.category.localizedCaseInsensitiveContains("anime") })

        func mutated(_ mutate: (inout [String: Any]) -> Void) throws -> Data {
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            mutate(&object)
            return try JSONSerialization.data(withJSONObject: object)
        }
        XCTAssertNil(LiveWallpaperCatalogueDocument.decode(try mutated { $0["manifestVersion"] = "latest" }))
        XCTAssertNil(LiveWallpaperCatalogueDocument.decode(try mutated { $0["schemaVersion"] = 99 }))
        XCTAssertNil(LiveWallpaperCatalogueDocument.decode(try mutated { manifest in
            var items = manifest["items"] as! [[String: Any]]
            items[0]["publicationState"] = "published-without-review"
            manifest["items"] = items
        }))
    }

    @MainActor
    func testVideoFixtureImportAndPlaybackWhenConfigured() async throws {
        let environment = ProcessInfo.processInfo.environment
        let fixturePaths = (environment["STUDIO_VIDEO_FIXTURES"] ?? environment["STUDIO_VIDEO_FIXTURE"] ?? "")
            .split(separator: ":").map(String.init).filter { !$0.isEmpty }
        guard !fixturePaths.isEmpty else {
            throw XCTSkip("Set STUDIO_VIDEO_FIXTURE to run the local video integration test.")
        }
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let catalogueData = try Data(contentsOf: repository.appendingPathComponent("Resources/live-wallpapers.json"))
        let catalogue = try XCTUnwrap(LiveWallpaperCatalogueDocument.decode(catalogueData))
        for fixturePath in fixturePaths {
            let source = URL(fileURLWithPath: fixturePath)
            let entry = try XCTUnwrap(catalogue.items.first { $0.directMediaURL.lastPathComponent == source.lastPathComponent },
                                      "Fixture filename must map to a curated source record")
            let asset = AVURLAsset(url: source)
            let isPlayable = try await asset.load(.isPlayable)
            XCTAssertTrue(isPlayable)
            let sourceTracks = try await asset.loadTracks(withMediaType: .video)
            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            let sourceVideo = try XCTUnwrap(sourceTracks.first)
            let sourceSize = try await sourceVideo.load(.naturalSize)
            let sourceFPS = try await sourceVideo.load(.nominalFrameRate)
            let formatDescriptions = try await sourceVideo.load(.formatDescriptions)
            let subtype = formatDescriptions.first.map(CMFormatDescriptionGetMediaSubType) ?? 0
            let fourCCBytes = (0..<4).map { UInt8((subtype >> (24 - $0 * 8)) & 255) }
            let codec = String(bytes: fourCCBytes, encoding: .ascii) ?? "unknown"
            let sourceDuration = CMTimeGetSeconds(try await asset.load(.duration))
            print("Fixture \(entry.id): \(Int(sourceSize.width))x\(Int(sourceSize.height)), \(sourceFPS) fps, \(sourceDuration)s, \(codec), \(audioTracks.count) audio tracks")
            if entry.codec != "Not verified" { XCTAssertEqual(entry.codec, codec) }
            if let expectedFPS = entry.frameRate { XCTAssertEqual(Double(sourceFPS), expectedFPS, accuracy: 0.05) }
            if let expectedDuration = entry.duration { XCTAssertEqual(sourceDuration, expectedDuration, accuracy: 0.02) }
            let base = FileManager.default.temporaryDirectory.appendingPathComponent("StudioVideoFixture-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: base) }

            let library = Library(root: base.appendingPathComponent("Media", isDirectory: true))
            try await library.importFile(source, name: entry.title, category: entry.category, attribution: entry.attributionRecord)

            let wallpaper = try XCTUnwrap(library.items.first)
            XCTAssertEqual(wallpaper.width, Int(sourceSize.width.rounded()))
            XCTAssertEqual(wallpaper.height, Int(sourceSize.height.rounded()))
            XCTAssertGreaterThan(try XCTUnwrap(wallpaper.duration), 0)
            XCTAssertEqual(wallpaper.contentHash?.count, 64)
            XCTAssertTrue(LiveWallpaperTransferPolicy.checksumMatches(expected: entry.sha256, actual: try XCTUnwrap(wallpaper.contentHash)))
            XCTAssertEqual(wallpaper.fileSize, entry.estimatedFileSize)
            XCTAssertEqual(wallpaper.sourceContentID, entry.id)
            if let posterURL = library.poster(for: wallpaper) {
                XCTAssertTrue(FileManager.default.fileExists(atPath: posterURL.path))
            }

            let item = AVPlayerItem(url: library.file(for: wallpaper))
            let videoOutput = AVPlayerItemVideoOutput(pixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ])
            item.add(videoOutput)
            let player = AVPlayer(playerItem: item)
            player.isMuted = true
            player.play()
            defer { player.pause() }
            var decodedFrame: CVPixelBuffer?
            for _ in 0..<60 {
                if item.status == .failed { break }
                let itemTime = videoOutput.itemTime(forHostTime: CACurrentMediaTime())
                if videoOutput.hasNewPixelBuffer(forItemTime: itemTime),
                   let frame = videoOutput.copyPixelBuffer(forItemTime: itemTime, itemTimeForDisplay: nil) {
                    decodedFrame = frame
                    break
                }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertNotNil(decodedFrame, "AVPlayer produced no decoded frame: \(String(describing: item.error))")
            if let decodedFrame {
                XCTAssertGreaterThan(CVPixelBufferGetWidth(decodedFrame), 0)
                XCTAssertGreaterThan(CVPixelBufferGetHeight(decodedFrame), 0)
            }
            XCTAssertEqual(wallpaper.sourcePageURL, entry.sourcePageURL)
        }
    }

    @MainActor
    func testLiveCatalogueDownloadWhenConfigured() async throws {
        guard let id = ProcessInfo.processInfo.environment["STUDIO_LIVE_DOWNLOAD_ID"] else {
            throw XCTSkip("Set STUDIO_LIVE_DOWNLOAD_ID to exercise a live catalogue transfer.")
        }
        let repository = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: repository.appendingPathComponent("Resources/live-wallpapers.json"))
        let catalogue = try XCTUnwrap(LiveWallpaperCatalogueDocument.decode(data))
        let entry = try XCTUnwrap(catalogue.items.first { $0.id == id })
        let downloaded = try await LiveWallpaperDownloader.download(entry) { _ in }
        defer { try? FileManager.default.removeItem(at: downloaded) }

        let base = FileManager.default.temporaryDirectory.appendingPathComponent("StudioLiveDownload-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let library = Library(root: base.appendingPathComponent("Media", isDirectory: true))
        try await library.importFile(downloaded, name: entry.title, category: entry.category, attribution: entry.attributionRecord)
        let imported = try XCTUnwrap(library.items.first)
        XCTAssertEqual(imported.contentHash, entry.sha256)
        XCTAssertTrue(FileManager.default.fileExists(atPath: try XCTUnwrap(library.poster(for: imported)).path))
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
        try library.saveDisplayAssignment(DisplayAssignment(displayID: "display-internal", fingerprint: "apple:built-in:serial", displayName: "Built-in Display", wallpaperID: imported.id, lastKnownWidth: 1512, lastKnownHeight: 982), as: .independent, primary: true)
        try library.setWantsPlayback(false)
        library.recordUse(imported.id)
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
        XCTAssertEqual(restored.displayMode, .independent)
        XCTAssertEqual(restored.displayAssignments["display-internal"]?.wallpaperID, imported.id)
        XCTAssertEqual(restored.recentlyUsedWallpapers.map(\.id), [imported.id])
        XCTAssertFalse(restored.wantsPlayback)
        XCTAssertTrue(restored.items.first?.isFavorite == true)
        XCTAssertEqual(restored.collections.first?.name, "Evening")
        XCTAssertEqual(restored.collections.first?.wallpaperIDs, [imported.id])
    }

    @MainActor
    func testBatchImportReportsSuccessDuplicateAndFailureWithoutDroppingSuccessfulFiles() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("StudioBatchImport-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Media", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/pWQAAAAASUVORK5CYII=")!
        let first = base.appendingPathComponent("first.png")
        let duplicate = base.appendingPathComponent("duplicate.png")
        let unsupported = base.appendingPathComponent("notes.txt")
        try png.write(to: first)
        try png.write(to: duplicate)
        try Data("not a wallpaper".utf8).write(to: unsupported)

        let library = Library(root: root)
        let result = await library.importFiles([first, duplicate, unsupported])

        XCTAssertEqual(result.imported, ["first.png"])
        XCTAssertEqual(result.duplicates, ["duplicate.png"])
        XCTAssertEqual(result.failures.map(\.filename), ["notes.txt"])
        XCTAssertFalse(result.cancelled)
        XCTAssertEqual(library.items.count, 1)
        XCTAssertFalse(library.isImporting)
        XCTAssertTrue(library.importSummary?.contains("Imported 1 wallpaper") == true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: library.file(for: library.items[0]).path))
        XCTAssertEqual(Library(root: root).items.map(\.id), library.items.map(\.id))
    }

    @MainActor
    func testBatchImportCancellationKeepsCompletedItemsAndDoesNotStartRemainingFiles() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("StudioBatchCancel-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Media", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let png = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/pWQAAAAASUVORK5CYII=")!
        let first = base.appendingPathComponent("first.png")
        let second = base.appendingPathComponent("second.png")
        try png.write(to: first)
        try png.write(to: second)

        let library = Library(root: root)
        var checks = 0
        let result = await library.importFiles([first, second], cancellationRequested: {
            checks += 1
            return checks > 1
        })

        XCTAssertEqual(result.imported, ["first.png"])
        XCTAssertTrue(result.cancelled)
        XCTAssertEqual(library.items.count, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("second.png").path))
        XCTAssertTrue(library.importSummary?.contains("cancelled after 1 of 2") == true)
    }

    @MainActor
    func testOversizedImportIsRejectedBeforeReadingOrCopying() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("StudioOversizedImport-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Media", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let source = base.appendingPathComponent("large.mp4")
        XCTAssertTrue(FileManager.default.createFile(atPath: source.path, contents: nil))
        let file = try FileHandle(forWritingTo: source)
        try file.truncate(atOffset: UInt64(Library.maximumImportBytes) + 1)
        try file.close()

        let library = Library(root: root)
        do {
            try await library.importFile(source)
            XCTFail("Expected the file-size limit to reject this import")
        } catch let error as MediaImportError {
            guard case .tooLarge = error else { return XCTFail("Unexpected error: \(error)") }
        }
        XCTAssertTrue(library.items.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])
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
    func testInterruptedImportFilesArePreservedAtStartup() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("StudioRecovery-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Media", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let incomplete = root.appendingPathComponent(".orphan.importing")
        try Data([1, 2, 3]).write(to: incomplete)
        defer { try? FileManager.default.removeItem(at: base) }
        _ = Library(root: root)
        XCTAssertTrue(FileManager.default.fileExists(atPath: incomplete.path))
    }

    @MainActor
    func testVersionedLibraryRetainsRecordsWhenMediaIsMissing() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("StudioMissingMedia-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Media", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let item = Wallpaper(id: UUID(), name: "Preserved", filename: "missing.mp4", posterFilename: nil,
                             kind: "Video", width: 1920, height: 1080, duration: 5,
                             category: "All", contentHash: nil, addedAt: .now)
        let index = base.appendingPathComponent("library.json")
        let original = try JSONEncoder().encode(LibraryDocument(schemaVersion: LibraryDocument.currentSchema,
                                                                items: [item], activeID: item.id, wantsPlayback: true))
        try original.write(to: index)
        let library = Library(root: root)
        XCTAssertEqual(library.items.map(\.id), [item.id])
        XCTAssertEqual(try Data(contentsOf: index), original)
    }

    @MainActor
    func testInvalidLibraryIsNotReplacedOrReinterpretedAsEmptyCatalog() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("StudioInvalidLibrary-\(UUID().uuidString)", isDirectory: true)
        let root = base.appendingPathComponent("Media", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: base) }
        let index = base.appendingPathComponent("library.json")
        let original = Data(#"{"schemaVersion":99,"items":[]}"#.utf8)
        try original.write(to: index)
        let library = Library(root: root)
        XCTAssertNotNil(library.loadError)
        XCTAssertEqual(try Data(contentsOf: index), original)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: base.path).filter { $0.contains("pre-migration") }.count, 0)
    }
}

@MainActor
private final class TestDesktopMediaProvider: DesktopMediaProvider {
    let source: DesktopMediaSource
    let displayName = "Test provider"
    var state: DesktopMediaProviderState
    private(set) var transports: [DesktopMediaTransport] = []

    init(state: DesktopMediaProviderState, source: DesktopMediaSource = .appleMusic) { self.state = state; self.source = source }
    func snapshot() async -> DesktopMediaProviderState { state }
    func send(_ transport: DesktopMediaTransport) async -> DesktopMediaProviderState {
        transports.append(transport)
        return state
    }
}
