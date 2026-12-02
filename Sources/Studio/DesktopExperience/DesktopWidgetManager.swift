import AppKit
import AVFAudio
import Combine
import CryptoKit
import Foundation
import SwiftUI
import UniformTypeIdentifiers

enum DesktopAudioLevelMeter {
    static func normalizedLevel(rms: Float) -> Float {
        guard rms.isFinite, rms > 0 else { return 0 }
        let decibels = 20 * log10(rms)
        return min(max((decibels + 60) / 60, 0), 1)
    }
}

private final class DesktopAudioLevelMailbox: @unchecked Sendable {
    private let lock = NSLock()
    private var latestLevel: Float = 0

    func store(_ level: Float) {
        lock.lock()
        latestLevel = level
        lock.unlock()
    }

    func read() -> Float {
        lock.lock()
        defer { lock.unlock() }
        return latestLevel
    }
}

@MainActor
final class DesktopAudioVisualizerSampler: ObservableObject {
    enum State: Equatable {
        case idle
        case requestingPermission
        case running
        case permissionDenied
        case unavailable
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var level: Float = 0

    private let mailbox = DesktopAudioLevelMailbox()
    private var clients = Set<UUID>()
    private var engine: AVAudioEngine?
    private var hasTap = false
    private var levelTask: Task<Void, Never>?
    private var operationID = UUID()

    func start(for widgetID: UUID) {
        clients.insert(widgetID)
        guard engine == nil, state != .requestingPermission else { return }
        let operation = UUID()
        operationID = operation
        state = .requestingPermission
        Task { [weak self] in
            let granted: Bool
            if #available(macOS 14.0, *) {
                granted = await AVAudioApplication.requestRecordPermission()
            } else {
                granted = false
            }
            guard let self, self.operationID == operation else { return }
            guard granted else {
                self.state = AVAudioApplication.shared.recordPermission == .denied ? .permissionDenied : .unavailable
                return
            }
            self.beginCapture()
        }
    }

    func stop(for widgetID: UUID) {
        clients.remove(widgetID)
        guard clients.isEmpty else { return }
        stopCapture()
    }

    func stopAll() {
        clients.removeAll()
        stopCapture()
    }

    private func beginCapture() {
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0 else {
            state = .unavailable
            return
        }
        input.installTap(onBus: 0, bufferSize: 1_024, format: format) { [mailbox] buffer, _ in
            guard let channels = buffer.floatChannelData, buffer.frameLength > 0 else { return }
            let samples = channels[0]
            let stride = buffer.stride
            let frameCount = Int(buffer.frameLength)
            var sumOfSquares: Float = 0
            for frame in 0..<frameCount {
                let sample = samples[frame * stride]
                sumOfSquares += sample * sample
            }
            let rms = sqrt(sumOfSquares / Float(frameCount))
            mailbox.store(DesktopAudioLevelMeter.normalizedLevel(rms: rms))
        }
        hasTap = true
        do {
            try engine.start()
            self.engine = engine
            state = .running
            levelTask = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(50)) } catch { break }
                    guard let self, self.engine != nil else { break }
                    self.level = self.mailbox.read()
                }
                self?.levelTask = nil
            }
        } catch {
            if hasTap { input.removeTap(onBus: 0); hasTap = false }
            state = .failed(error.localizedDescription)
        }
    }

    private func stopCapture() {
        operationID = UUID()
        levelTask?.cancel()
        levelTask = nil
        if hasTap { engine?.inputNode.removeTap(onBus: 0); hasTap = false }
        engine?.stop()
        engine = nil
        mailbox.store(0)
        level = 0
        state = .idle
    }
}

struct DesktopGitStatusSnapshot: Equatable, Sendable {
    var branch: String
    var changedFiles: Int
    var sampledAt: Date
    var error: String?

    var isClean: Bool { error == nil && changedFiles == 0 }

    static func parse(_ output: String, sampledAt: Date = .now) -> Self? {
        let lines = output.split(whereSeparator: \.isNewline)
        guard let header = lines.first, header.hasPrefix("## ") else { return nil }
        let branch = header.dropFirst(3).split(separator: "...").first.map(String.init) ?? String(header.dropFirst(3))
        guard !branch.isEmpty else { return nil }
        return Self(branch: branch, changedFiles: max(0, lines.count - 1), sampledAt: sampledAt)
    }
}

struct DesktopRepositoryBookmarkStore {
    let root: URL

    static var applicationSupportRoot: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return support.appendingPathComponent("Studio/DesktopWidgets/Repositories", isDirectory: true)
    }

    func save(_ bookmark: Data, for id: UUID) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try bookmark.write(to: fileURL(for: id), options: .atomic)
    }

    func load(for id: UUID) -> Data? { try? Data(contentsOf: fileURL(for: id)) }
    func remove(for id: UUID) { try? FileManager.default.removeItem(at: fileURL(for: id)) }

    private func fileURL(for id: UUID) -> URL { root.appendingPathComponent("\(id.uuidString).bookmark") }
}

enum DesktopGitStatusReader {
    static func read(bookmarkData: Data, now: Date = .now) -> DesktopGitStatusSnapshot {
        var stale = false
        do {
            let folder = try URL(resolvingBookmarkData: bookmarkData, options: .withSecurityScope,
                                 relativeTo: nil, bookmarkDataIsStale: &stale)
            _ = stale // A stale bookmark can still resolve; the selected folder remains user-authorized.
            let scoped = folder.startAccessingSecurityScopedResource()
            defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
            guard folder.isFileURL else { return failureSnapshot("Choose a local folder.", now: now) }
            let outputURL = FileManager.default.temporaryDirectory.appendingPathComponent("studio-git-status-\(UUID().uuidString)")
            guard FileManager.default.createFile(atPath: outputURL.path, contents: nil) else { return failureSnapshot("Couldn’t create a temporary status file.", now: now) }
            defer { try? FileManager.default.removeItem(at: outputURL) }

            let output = try FileHandle(forWritingTo: outputURL)
            defer { try? output.close() }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            process.arguments = ["-c", "core.fsmonitor=false", "--no-optional-locks", "-C", folder.path,
                                "status", "--porcelain=1", "--branch", "--untracked-files=no", "--ignore-submodules=all"]
            process.standardOutput = output
            process.standardError = output
            var environment = ProcessInfo.processInfo.environment
            environment["GIT_CONFIG_NOSYSTEM"] = "1"
            environment["GIT_CONFIG_GLOBAL"] = "/dev/null"
            environment["GIT_TERMINAL_PROMPT"] = "0"
            environment["GIT_OPTIONAL_LOCKS"] = "0"
            process.environment = environment
            let exited = DispatchSemaphore(value: 0)
            process.terminationHandler = { _ in exited.signal() }
            try process.run()
            guard exited.wait(timeout: .now() + .seconds(12)) == .success else {
                process.terminate()
                _ = exited.wait(timeout: .now() + .seconds(1))
                return failureSnapshot("Git status timed out after 12 seconds.", now: now)
            }
            guard process.terminationStatus == 0 else { return failureSnapshot("Couldn’t read repository status. Confirm the folder is a Git working copy.", now: now) }
            try output.close()
            let input = try FileHandle(forReadingFrom: outputURL)
            let data = try input.read(upToCount: 64 * 1_024) ?? Data()
            try input.close()
            guard data.count < 64 * 1_024 else { return failureSnapshot("Repository status is too large to summarize safely.", now: now) }
            guard let text = String(data: data, encoding: .utf8), let parsed = DesktopGitStatusSnapshot.parse(text, sampledAt: now) else {
                return failureSnapshot("Git returned an unreadable status.", now: now)
            }
            return parsed
        } catch {
            return failureSnapshot("Repository access failed: \(error.localizedDescription)", now: now)
        }
    }

    private static func failureSnapshot(_ message: String, now: Date) -> DesktopGitStatusSnapshot {
        DesktopGitStatusSnapshot(branch: "Unavailable", changedFiles: 0, sampledAt: now, error: message)
    }
}

@MainActor
final class DesktopDeveloperStatusSampler: ObservableObject {
    @Published private(set) var snapshots: [UUID: DesktopGitStatusSnapshot] = [:]
    private var clients: [UUID: Data] = [:]
    private var task: Task<Void, Never>?
    private let bookmarkStore: DesktopRepositoryBookmarkStore

    init(bookmarkStore: DesktopRepositoryBookmarkStore = DesktopRepositoryBookmarkStore(root: DesktopRepositoryBookmarkStore.applicationSupportRoot)) {
        self.bookmarkStore = bookmarkStore
    }

    func acquire(_ widgetID: UUID, repositoryID: UUID) {
        guard let bookmark = bookmarkStore.load(for: repositoryID) else {
            snapshots[widgetID] = DesktopGitStatusSnapshot(branch: "Unavailable", changedFiles: 0, sampledAt: .now, error: "Choose this repository again to restore access.")
            return
        }
        clients[widgetID] = bookmark
        startIfNeeded()
    }

    func release(_ widgetID: UUID) {
        clients.removeValue(forKey: widgetID)
        snapshots.removeValue(forKey: widgetID)
        if clients.isEmpty { task?.cancel(); task = nil }
    }

    func stop() {
        clients.removeAll()
        snapshots.removeAll()
        task?.cancel()
        task = nil
    }

    private func startIfNeeded() {
        guard task == nil else { return }
        task = Task { @MainActor [weak self] in
            while !Task.isCancelled, let self, !self.clients.isEmpty {
                let currentClients = self.clients
                var uniqueBookmarks: [String: (Data, [UUID])] = [:]
                for (id, data) in currentClients {
                    let key = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
                    uniqueBookmarks[key, default: (data, [])].1.append(id)
                }
                for (_, (data, ids)) in uniqueBookmarks {
                    guard !Task.isCancelled else { break }
                    let snapshot = await Task.detached(priority: .utility) { DesktopGitStatusReader.read(bookmarkData: data) }.value
                    for id in ids where self.clients[id] == data { self.snapshots[id] = snapshot }
                }
                do { try await Task.sleep(for: .seconds(60)) } catch { break }
            }
            self?.task = nil
        }
    }
}

@MainActor
final class DesktopWidgetManager: ObservableObject {
    static let supportedKinds = DesktopWidgetKind.desktopRuntimeAvailable

    @Published private(set) var document: DesktopWidgetDocument
    @Published private(set) var persistenceError: String?
    @Published private(set) var sceneNotice: String?
    @Published var isEditing = false
    @Published private(set) var selectedWidgetID: UUID?
    let sampling = DesktopWidgetSamplingHub()
    let systemMetrics = DesktopSystemMetricsSampler()
    let developerStatus = DesktopDeveloperStatusSampler()
    let weather = DesktopWeatherSampler()
    let audioVisualizer = DesktopAudioVisualizerSampler()

    private let store: DesktopWidgetDocumentStore
    private var visibleWindows = Set<UUID>()
    private var requestedWindows = Set<UUID>()
    private var canPersist = true

    init(store: DesktopWidgetDocumentStore = DesktopWidgetDocumentStore(fileURL: DesktopWidgetDocumentStore.applicationSupportURL)) {
        self.store = store
        do {
            document = try store.load()
        } catch {
            document = DesktopWidgetDocument()
            canPersist = false
            persistenceError = "Studio couldn’t read the desktop layout. It has been kept untouched; widget changes are disabled until the file is repaired."
        }
        systemMetrics.setPerformanceProfile(DesktopPerformanceProfile(rawValue: activeScene?.performanceProfile ?? "automatic") ?? .automatic)
    }

    var activeScene: DesktopScene? { document.scenes.first { $0.id == document.activeSceneID } }

    func isWindowOpen(_ id: UUID) -> Bool { visibleWindows.contains(id) || requestedWindows.contains(id) }

    /// Reserves one WindowGroup value before asking SwiftUI to open it. This prevents
    /// simultaneous scene and display reconciliation callbacks from opening duplicates.
    func requestWindow(_ id: UUID) -> Bool {
        guard let widget = widget(id), Self.supportedKinds.contains(widget.kind),
              !visibleWindows.contains(id), requestedWindows.insert(id).inserted else { return false }
        return true
    }

    func cancelWindowRequest(_ id: UUID) { requestedWindows.remove(id) }

    func selectWidget(_ id: UUID) { selectedWidgetID = id }

    func finishInteractiveGeometry(_ id: UUID, frame: CGRect, on screens: [NSScreen], snapToGrid: Bool) {
        guard widget(id) != nil, !screens.isEmpty else { return }
        let target = DesktopWidgetInteractionMath.nearestDisplay(to: CGPoint(x: frame.midX, y: frame.midY),
                                                                 in: screens.map(\.frame))
        guard let screen = screens.first(where: { $0.frame == target }),
              let displayID = StudioDisplay(screen: screen)?.id else {
            return
        }
        persistInteractiveGeometry(id, frame: frame, displayFrame: screen.frame, displayID: displayID, snapToGrid: snapToGrid)
    }

    func persistInteractiveGeometry(_ id: UUID, frame: CGRect, displayFrame: CGRect, displayID: String, snapToGrid: Bool) {
        guard widget(id) != nil, UUID(uuidString: displayID) != nil, displayFrame.width > 0, displayFrame.height > 0 else { return }
        let bounded = DesktopWidgetInteractionMath.moved(frame, by: .zero, within: [displayFrame])
        let normalized = DesktopWidgetInteractionMath.normalizedFrame(bounded, in: displayFrame)
        var x = normalized.x, y = normalized.y
        if snapToGrid {
            let snapped = DesktopWidgetLayoutMath.snappedOrigin(x: x, y: y, width: normalized.width, height: normalized.height,
                                                                 displayWidth: displayFrame.width, displayHeight: displayFrame.height)
            x = snapped.x
            y = snapped.y
        }
        updateWidget(id) {
            $0.displayID = displayID
            $0.x = x
            $0.y = y
            $0.width = min(normalized.width, 1 - x)
            $0.height = min(normalized.height, 1 - y)
        }
    }

    func add(_ kind: DesktopWidgetKind, on displayID: String) {
        guard Self.supportedKinds.contains(kind), !displayID.isEmpty else { return }
        var candidate = document
        var scene = candidate.scenes.first(where: { $0.id == candidate.activeSceneID })
            ?? DesktopScene(id: UUID(), name: "My Desktop", wallpaperAssignments: [:], widgets: [])
        let occupied = scene.widgets.filter { $0.displayID == displayID }.map {
            CGRect(x: $0.x, y: $0.y, width: $0.width, height: $0.height)
        }
        guard let placement = DesktopWidgetLayoutMath.firstAvailablePlacement(occupied: occupied) else {
            sceneNotice = "There isn’t enough free space for another widget on this display. Move or remove a widget, then try again."
            return
        }
        var configuration: [String: String] = kind == .focusTimer ? ["durationMinutes": "25"] : [:]
        if kind == .countdown { configuration["targetEpoch"] = String(Date.now.addingTimeInterval(7 * 86_400).timeIntervalSince1970) }
        if kind == .worldClock { configuration["zones"] = "America/New_York, Europe/London, Asia/Tokyo" }
        if kind == .sunMoon { configuration["timeZone"] = TimeZone.current.identifier }
        let widget = DesktopWidgetInstance(id: UUID(), kind: kind, displayID: displayID,
                                           x: placement.minX, y: placement.minY,
                                           width: placement.width, height: placement.height,
                                           isLocked: false, groupID: nil,
                                           configuration: configuration)
        scene.widgets.append(widget)
        if let index = candidate.scenes.firstIndex(where: { $0.id == scene.id }) {
            candidate.scenes[index] = scene
        } else {
            candidate.scenes.append(scene)
        }
        candidate.activeSceneID = scene.id
        commit(candidate)
        if persistenceError == nil { sceneNotice = nil }
    }

    func createScene(named rawName: String) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        var candidate = document
        let scene = DesktopScene(id: UUID(), name: name, wallpaperAssignments: [:], widgets: [])
        candidate.scenes.append(scene)
        candidate.activeSceneID = scene.id
        commit(candidate)
    }

    @discardableResult
    func saveActiveSceneAs(named rawName: String) -> DesktopScene? {
        guard canPersist, let activeScene else { return nil }
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            persistenceError = "Enter a name before saving this Scene."
            return nil
        }
        var copy = activeScene
        copy.id = UUID()
        copy.name = name
        copy.packageID = nil
        copy.widgets = activeScene.widgets.map { widget in
            var duplicate = widget
            duplicate.id = UUID()
            return duplicate
        }
        var candidate = document
        candidate.scenes.append(copy)
        candidate.activeSceneID = copy.id
        do {
            try store.save(candidate)
            document = candidate
            systemMetrics.setPerformanceProfile(DesktopPerformanceProfile(rawValue: copy.performanceProfile) ?? .automatic)
            persistenceError = nil
            return copy
        } catch {
            persistenceError = "Studio couldn’t save this Scene. The last saved layout is still available. (\(error.localizedDescription))"
            return nil
        }
    }

    @discardableResult
    func activateScene(_ id: UUID) -> DesktopScene? {
        guard document.scenes.contains(where: { $0.id == id }) else { return nil }
        var candidate = document
        candidate.activeSceneID = id
        commit(candidate)
        return document.activeSceneID == id ? activeScene : nil
    }

    func setSceneNotice(_ notice: String?) { sceneNotice = notice }

    func setPerformanceProfile(_ profile: DesktopPerformanceProfile) {
        guard var scene = activeScene else { return }
        guard scene.performanceProfile != profile.rawValue else { return }
        scene.performanceProfile = profile.rawValue
        var candidate = document
        guard let index = candidate.scenes.firstIndex(where: { $0.id == scene.id }) else { return }
        candidate.scenes[index] = scene
        commit(candidate)
    }

    @discardableResult
    func install(_ rawPackage: DesktopScenePackage, on displayID: String, wallpaperID: UUID?) -> DesktopScene? {
        install(rawPackage, on: [DesktopSceneDisplayTarget(id: displayID, isPrimary: true, isBuiltIn: true)], wallpaperID: wallpaperID)
    }

    @discardableResult
    func install(_ rawPackage: DesktopScenePackage, on displays: [DesktopSceneDisplayTarget], wallpaperID: UUID?) -> DesktopScene? {
        guard canPersist, !displays.isEmpty, Set(displays.map(\.id)).count == displays.count,
              displays.allSatisfy({ UUID(uuidString: $0.id) != nil }),
              let package = try? rawPackage.validated() else { return nil }
        let displayID = displays.first(where: \.isPrimary)?.id ?? displays[0].id
        var candidate = document
        var name = package.name
        var suffix = 2
        while candidate.scenes.contains(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
            name = "\(package.name) (\(suffix))"
            suffix += 1
        }
        let widgets = package.widgets.flatMap { preset in
            targetDisplayIDs(for: preset.displayRole, displays: displays, primaryID: displayID).map { targetID in
                DesktopWidgetInstance(id: UUID(), kind: preset.kind, displayID: targetID,
                                      x: preset.x, y: preset.y, width: preset.width, height: preset.height,
                                      isLocked: false, groupID: nil, configuration: preset.configuration)
            }
        }
        let wallpaperAssignments = wallpaperID.map { id in
            Dictionary(uniqueKeysWithValues: displays.map { ($0.id, id) })
        } ?? [:]
        let scene = DesktopScene(id: UUID(), name: name,
                                 wallpaperAssignments: wallpaperAssignments,
                                 widgets: widgets, packageID: package.id,
                                 preferredWallpaperContentID: package.resolvedWallpaperContentID,
                                 themeTokens: package.themeTokens,
                                 performanceProfile: package.performanceProfile)
        candidate.scenes.append(scene)
        candidate.activeSceneID = scene.id
        do {
            try store.save(candidate)
            document = candidate
            systemMetrics.setPerformanceProfile(DesktopPerformanceProfile(rawValue: scene.performanceProfile) ?? .automatic)
            persistenceError = nil
            if package.resolvedWallpaperContentID == nil {
                sceneNotice = "\(package.name) is installed without a wallpaper assignment. The current wallpaper is unchanged."
            } else if wallpaperID == nil {
                sceneNotice = "\(package.name) is installed. Its preferred wallpaper isn’t in your library, so the current wallpaper is unchanged."
            } else {
                sceneNotice = "\(package.name) is installed."
            }
            return scene
        } catch {
            persistenceError = "Studio couldn’t save this Scene. Your previous desktop layout remains available."
            return nil
        }
    }

    private func targetDisplayIDs(for role: DesktopScenePackage.DisplayRole,
                                  displays: [DesktopSceneDisplayTarget],
                                  primaryID: String) -> [String] {
        switch role {
        case .primary:
            return [primaryID]
        case .allDisplays:
            return displays.map(\.id)
        case .builtInDisplays:
            let matches = displays.filter(\.isBuiltIn).map(\.id)
            return matches.isEmpty ? [primaryID] : matches
        case .externalDisplays:
            let matches = displays.filter { !$0.isBuiltIn }.map(\.id)
            return matches.isEmpty ? [primaryID] : matches
        }
    }

    func wallpaperFallback(for sceneID: UUID, displayIDs: [String], reason: String) {
        guard var scene = document.scenes.first(where: { $0.id == sceneID }) else { return }
        for displayID in displayIDs { scene.wallpaperAssignments.removeValue(forKey: displayID) }
        var candidate = document
        guard let index = candidate.scenes.firstIndex(where: { $0.id == sceneID }) else { return }
        candidate.scenes[index] = scene
        do {
            try store.save(candidate)
            document = candidate
            sceneNotice = "The Scene widgets are installed, but its wallpaper couldn’t be applied. \(reason)"
        } catch {
            persistenceError = "The Scene was installed, but Studio couldn’t update its wallpaper fallback record."
        }
    }

    func remove(_ widgetID: UUID) {
        guard var candidateScene = activeScene else { return }
        let repositoryID = candidateScene.widgets.first(where: { $0.id == widgetID })?
            .configuration["repositoryID"].flatMap(UUID.init(uuidString:))
        candidateScene.widgets.removeAll { $0.id == widgetID }
        var candidate = document
        guard let index = candidate.scenes.firstIndex(where: { $0.id == candidateScene.id }) else { return }
        candidate.scenes[index] = candidateScene
        commit(candidate)
        if let repositoryID,
           !document.scenes.flatMap(\.widgets).contains(where: { $0.configuration["repositoryID"] == repositoryID.uuidString }) {
            DesktopRepositoryBookmarkStore(root: DesktopRepositoryBookmarkStore.applicationSupportRoot).remove(for: repositoryID)
        }
    }

    func updateConfiguration(_ configuration: [String: String], for widgetID: UUID) {
        updateWidget(widgetID) { $0.configuration = configuration }
    }

    func updateGeometry(_ rect: CGRect, for widgetID: UUID, on display: NSScreen, snapToGrid: Bool = false) {
        let frame = display.frame
        guard frame.width > 0, frame.height > 0 else { return }
        let normalized = DesktopWidgetInteractionMath.normalizedFrame(rect, in: frame)
        var x = normalized.x, y = normalized.y
        if snapToGrid {
            let snapped = DesktopWidgetLayoutMath.snappedOrigin(x: x, y: y, width: normalized.width, height: normalized.height,
                                                                 displayWidth: frame.width, displayHeight: frame.height)
            x = snapped.x
            y = snapped.y
        }
        updateWidget(widgetID) {
            if let displayID = StudioDisplay(screen: display)?.id { $0.displayID = displayID }
            $0.x = x
            $0.y = y
            $0.width = min(normalized.width, 1 - x)
            $0.height = min(normalized.height, 1 - y)
        }
    }

    func alignWidget(_ widgetID: UUID, to alignment: DesktopWidgetAlignment) {
        guard let current = widget(widgetID) else { return }
        let aligned = DesktopWidgetLayoutMath.alignedRect(x: current.x, y: current.y,
                                                           width: current.width, height: current.height,
                                                           to: alignment)
        updateWidget(widgetID) {
            $0.x = aligned.minX
            $0.y = aligned.minY
        }
    }

    func setLocked(_ locked: Bool, for widgetID: UUID) {
        updateWidget(widgetID) { $0.isLocked = locked }
    }

    func widget(_ id: UUID) -> DesktopWidgetInstance? { activeScene?.widgets.first { $0.id == id } }

    func windowAppeared(_ widget: DesktopWidgetInstance) {
        requestedWindows.remove(widget.id)
        visibleWindows.insert(widget.id)
        sampling.acquire(widget.id, kind: widget.kind)
        if Self.systemMetricKinds.contains(widget.kind) { systemMetrics.acquire(widget.id) }
        if widget.kind == .developerStatus, let repositoryID = widget.configuration["repositoryID"].flatMap(UUID.init(uuidString:)) {
            developerStatus.acquire(widget.id, repositoryID: repositoryID)
        }
        if widget.kind == .weather { configureWeather(widget) }
    }

    func windowConfigurationChanged(_ widget: DesktopWidgetInstance) {
        if widget.kind == .developerStatus {
            if let repositoryID = widget.configuration["repositoryID"].flatMap(UUID.init(uuidString:)) {
                developerStatus.acquire(widget.id, repositoryID: repositoryID)
            } else {
                developerStatus.release(widget.id)
            }
        } else if widget.kind == .weather {
            configureWeather(widget)
        }
    }

    private func configureWeather(_ widget: DesktopWidgetInstance) {
        let defaults = UserDefaults.standard
        let contact = defaults.string(forKey: "studio.weatherContact") ?? ""
        let accepted = defaults.string(forKey: "studio.weatherTermsAcceptedVersion") == DesktopWeatherSampler.requiredTermsVersion
        let request = DesktopWeatherRequest.make(configuration: widget.configuration, contactEmail: contact)
        weather.configure(widgetID: widget.id, request: request, acceptedTerms: accepted)
    }

    func windowDisappeared(_ id: UUID) {
        requestedWindows.remove(id)
        visibleWindows.remove(id)
        sampling.release(id)
        systemMetrics.release(id)
        developerStatus.release(id)
        weather.release(id)
        audioVisualizer.stop(for: id)
    }

    func shutdown() {
        sampling.stop()
        systemMetrics.stop()
        developerStatus.stop()
        weather.stop()
        audioVisualizer.stopAll()
        visibleWindows.removeAll()
        requestedWindows.removeAll()
    }

    private func updateWidget(_ id: UUID, change: (inout DesktopWidgetInstance) -> Void) {
        guard var scene = activeScene, let widgetIndex = scene.widgets.firstIndex(where: { $0.id == id }) else { return }
        change(&scene.widgets[widgetIndex])
        var candidate = document
        guard let sceneIndex = candidate.scenes.firstIndex(where: { $0.id == scene.id }) else { return }
        candidate.scenes[sceneIndex] = scene
        commit(candidate)
    }

    private func commit(_ candidate: DesktopWidgetDocument) {
        guard canPersist else { return }
        do {
            try store.save(candidate)
            document = candidate
            systemMetrics.setPerformanceProfile(DesktopPerformanceProfile(rawValue: activeScene?.performanceProfile ?? "automatic") ?? .automatic)
            persistenceError = nil
        } catch {
            persistenceError = "Studio couldn’t save this desktop layout. The last saved layout is still available."
        }
    }

    private static let systemMetricKinds: Set<DesktopWidgetKind> = [.cpuMonitor, .memoryMonitor, .networkMonitor, .storageMonitor, .batteryPower]
}

@MainActor
final class DesktopWidgetSamplingHub: ObservableObject {
    @Published private(set) var second = Date()
    @Published private(set) var minute = Date()
    private var clients: [UUID: DesktopWidgetKind] = [:]
    private var task: Task<Void, Never>?

    func acquire(_ id: UUID, kind: DesktopWidgetKind) {
        clients[id] = kind
        guard task == nil, clients.values.contains(where: Self.needsTimeUpdates) else { return }
        task = Task { @MainActor [weak self] in
            var lastMinute = Calendar.current.component(.minute, from: .now)
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { break }
                guard let self, !Task.isCancelled else { break }
                let now = Date.now
                self.second = now
                let currentMinute = Calendar.current.component(.minute, from: now)
                if currentMinute != lastMinute {
                    lastMinute = currentMinute
                    self.minute = now
                }
                if !self.clients.values.contains(where: Self.needsTimeUpdates) { break }
            }
            self?.task = nil
        }
    }

    func release(_ id: UUID) {
        clients.removeValue(forKey: id)
        if !clients.values.contains(where: Self.needsTimeUpdates) {
            task?.cancel()
            task = nil
        }
    }

    func stop() {
        clients.removeAll()
        task?.cancel()
        task = nil
    }

    private static func needsTimeUpdates(_ kind: DesktopWidgetKind) -> Bool {
        [.clockDate, .calendarAgenda, .countdown, .focusTimer, .worldClock, .sunMoon].contains(kind)
    }
}

struct DesktopWidgetWindowView: View {
    let widgetID: UUID
    @EnvironmentObject private var manager: DesktopWidgetManager
    @EnvironmentObject private var topology: DisplayTopologyManager
    @EnvironmentObject private var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var liveFrame: CGRect?

    private var widget: DesktopWidgetInstance? { manager.widget(widgetID) }

    var body: some View {
        Group {
            if let widget {
                let persistedFrame = topology.screen(for: widget.displayID).map {
                    DesktopWidgetInteractionMath.globalFrame(x: widget.x, y: widget.y, width: widget.width, height: widget.height, in: $0.frame)
                } ?? CGRect(x: 0, y: 0, width: 300, height: 220)
                let frame = liveFrame ?? persistedFrame
                ZStack {
                    widgetContent(widget)
                        .environment(\.desktopWidgetTheme, DesktopWidgetTheme(tokens: manager.activeScene?.themeTokens ?? [:]))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .allowsHitTesting(!manager.isEditing)
                    if manager.isEditing {
                        DesktopWidgetEditOverlay(widget: widget, frame: frame, manager: manager, liveFrame: $liveFrame)
                    }
                }
                .frame(width: max(160, frame.width), height: max(110, frame.height))
                .background(WindowPlacementAccessor(widget: widget, topology: topology, frameOverride: frame))
                .onAppear { manager.windowAppeared(widget) }
                .onDisappear { manager.windowDisappeared(widget.id) }
            } else {
                ContentUnavailableView("Widget unavailable", systemImage: "widget.small", description: Text("This widget was removed from the active desktop Scene."))
                    .frame(width: 300, height: 220)
            }
        }
        .onChange(of: manager.widget(widgetID)) { _, current in
            if current == nil { dismiss() }
            else if let current { manager.windowConfigurationChanged(current) }
        }
    }

    @ViewBuilder
    private func widgetContent(_ widget: DesktopWidgetInstance) -> some View {
        switch widget.kind {
        case .clockDate: DesktopClockWidget(sampling: manager.sampling)
        case .worldClock: DesktopWorldClockWidget(widget: widget, manager: manager, sampling: manager.sampling)
        case .sunMoon: DesktopSunMoonWidget(widget: widget, manager: manager, sampling: manager.sampling)
        case .weather: DesktopWeatherWidget(widget: widget, manager: manager)
        case .calendarAgenda: DesktopCalendarWidget(sampling: manager.sampling)
        case .countdown: DesktopCountdownWidget(widget: widget, manager: manager, sampling: manager.sampling)
        case .focusTimer: DesktopFocusTimerWidget(widget: widget, manager: manager, sampling: manager.sampling)
        case .notes: DesktopNotesWidget(widget: widget, manager: manager)
        case .tasks: DesktopTasksWidget(widget: widget, manager: manager)
        case .appLauncher: DesktopAppLauncherWidget(widget: widget, manager: manager)
        case .developerStatus: DesktopDeveloperStatusWidget(widget: widget, manager: manager)
        case .photoFrame: DesktopPhotoFrameWidget(widget: widget, manager: manager, library: library)
        case .dailyInspiration: DesktopDailyInspirationWidget(sampling: manager.sampling)
        case .nowPlaying: DesktopNowPlayingWidget(widget: widget, library: library, topology: topology)
        case .audioVisualiser: DesktopAudioVisualizerWidget(widgetID: widget.id, sampler: manager.audioVisualizer)
        case .cpuMonitor, .memoryMonitor, .networkMonitor, .storageMonitor, .batteryPower:
            DesktopSystemWidget(kind: widget.kind, sampler: manager.systemMetrics)
        }
    }
}

private struct DesktopWidgetEditOverlay: View {
    let widget: DesktopWidgetInstance
    let frame: CGRect
    @ObservedObject var manager: DesktopWidgetManager
    @Binding var liveFrame: CGRect?
    @State private var dragStartFrame: CGRect?
    @State private var snapToGrid = true

    private var isSelected: Bool { manager.selectedWidgetID == widget.id }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 14)
                    .stroke(isSelected ? Color.accentColor : .white.opacity(0.48), style: StrokeStyle(lineWidth: isSelected ? 2 : 1.2, dash: isSelected ? [] : [5, 4]))
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Image(systemName: "hand.draw.fill")
                            .onHover { if $0 { NSCursor.openHand.set() } else { NSCursor.arrow.set() } }
                            .gesture(moveGesture)
                            .help(widget.isLocked ? "Unlock this widget to move it" : "Drag here to move the widget")
                        Button(widget.kind.title) { manager.selectWidget(widget.id) }
                            .buttonStyle(.plain).font(.caption.weight(.semibold)).lineLimit(1)
                        Spacer(minLength: 2)
                        Menu {
                            Section("Align to Display") {
                                ForEach(DesktopWidgetAlignment.allCases, id: \.self) { alignment in
                                    Button(alignment.title) { manager.alignWidget(widget.id, to: alignment) }
                                }
                            }
                            Toggle("Snap to 16-point grid", isOn: $snapToGrid)
                            Button(widget.isLocked ? "Unlock Widget" : "Lock Widget") { manager.setLocked(!widget.isLocked, for: widget.id) }
                            Button("Remove Widget", systemImage: "trash", role: .destructive) { manager.remove(widget.id) }
                        } label: { Image(systemName: "ellipsis") }
                            .menuStyle(.borderlessButton).help("Widget editing controls")
                    }
                    .padding(.horizontal, 10).padding(.vertical, 7)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(8)
                    Spacer(minLength: 0)
                }
                if isSelected && !widget.isLocked {
                    ForEach(DesktopWidgetResizeDirection.allCases, id: \.rawValue) { direction in
                        resizeHandle(direction)
                            .position(handlePoint(direction, size: proxy.size))
                    }
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { manager.selectWidget(widget.id) }
        }
    }

    private func resizeHandle(_ direction: DesktopWidgetResizeDirection) -> some View {
        Circle().fill(.regularMaterial).overlay(Circle().stroke(Color.accentColor, lineWidth: 1.5))
            .frame(width: 14, height: 14)
            .frame(width: 24, height: 24)
            .onHover { hovering in
                guard hovering else { NSCursor.arrow.set(); return }
                if [.left, .right].contains(direction) { NSCursor.resizeLeftRight.set() }
                else if [.top, .bottom].contains(direction) { NSCursor.resizeUpDown.set() }
                else { NSCursor.crosshair.set() }
            }
            .gesture(resizeGesture(direction))
            .accessibilityLabel("Resize (direction.rawValue)")
    }

    private func handlePoint(_ direction: DesktopWidgetResizeDirection, size: CGSize) -> CGPoint {
        let x: CGFloat = [.left, .topLeft, .bottomLeft].contains(direction) ? 0 : ([.right, .topRight, .bottomRight].contains(direction) ? size.width : size.width / 2)
        let y: CGFloat = [.top, .topLeft, .topRight].contains(direction) ? 0 : ([.bottom, .bottomLeft, .bottomRight].contains(direction) ? size.height : size.height / 2)
        return CGPoint(x: x, y: y)
    }

    private var moveGesture: some Gesture {
        DragGesture(minimumDistance: 0).onChanged { value in
            guard !widget.isLocked else { return }
            let start: CGRect
            if let dragStartFrame { start = dragStartFrame }
            else { start = frame; dragStartFrame = frame; manager.selectWidget(widget.id) }
            let translation = CGSize(width: value.translation.width, height: -value.translation.height)
            liveFrame = DesktopWidgetInteractionMath.moved(start, by: translation, within: NSScreen.screens.map(\.frame))
            NSCursor.closedHand.set()
        }.onEnded { _ in finishInteraction() }
    }

    private func resizeGesture(_ direction: DesktopWidgetResizeDirection) -> some Gesture {
        DragGesture(minimumDistance: 0).onChanged { value in
            guard !widget.isLocked else { return }
            let start: CGRect
            if let dragStartFrame { start = dragStartFrame }
            else { start = frame; dragStartFrame = frame; manager.selectWidget(widget.id) }
            let translation = CGSize(width: value.translation.width, height: -value.translation.height)
            let display = DesktopWidgetInteractionMath.nearestDisplay(to: CGPoint(x: start.midX, y: start.midY), in: NSScreen.screens.map(\.frame))
            let minimum = CGSize(width: max(180, display.width * 0.12), height: max(120, display.height * 0.12))
            liveFrame = DesktopWidgetInteractionMath.resized(start, by: translation, direction: direction, within: display, minimum: minimum)
        }.onEnded { _ in finishInteraction() }
    }

    private func finishInteraction() {
        dragStartFrame = nil
        if let liveFrame { manager.finishInteractiveGeometry(widget.id, frame: liveFrame, on: NSScreen.screens, snapToGrid: snapToGrid) }
        liveFrame = nil
        NSCursor.arrow.set()
    }
}

private struct DesktopNowPlayingWidget: View {
    let widget: DesktopWidgetInstance
    @ObservedObject var library: Library
    @ObservedObject var topology: DisplayTopologyManager
    @EnvironmentObject private var engine: DesktopEngine

    private var display: StudioDisplay? { topology.displays.first { $0.id == widget.displayID } }
    private var isPlaying: Bool { display.map { engine.wantsPlayback(on: $0) } ?? false }
    private var current: Wallpaper? {
        guard let display else { return nil }
        let assignedID = library.assignment(for: display, connectedDisplays: topology.displays)?.wallpaperID
        return library.items.first { $0.id == assignedID }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("STUDIO PLAYBACK").font(.caption2.weight(.semibold)).tracking(1.2)
                    .foregroundStyle(.white.opacity(0.68))
                Spacer()
                Image(systemName: "desktopcomputer").foregroundStyle(.white.opacity(0.65))
                    .accessibilityHidden(true)
            }
            if let current {
                HStack(spacing: 12) {
                    wallpaperArt(current)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(current.name).font(.headline).lineLimit(2)
                        Text(current.kind == "Video" ? engine.displayPlaybackStates[widget.displayID]?.title ?? "Preparing" : "Still wallpaper")
                            .font(.caption).foregroundStyle(.white.opacity(0.72))
                    }
                }
                HStack(spacing: 18) {
                    Button {
                        if let display { engine.next(on: display, offset: -1) }
                    } label: { Image(systemName: "backward.end.fill") }
                        .disabled(display == nil || library.items.isEmpty)
                        .accessibilityLabel("Previous wallpaper on this display")
                    Button {
                        if let display { engine.togglePlayback(on: display) }
                    } label: {
                        Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    }
                        .disabled(display == nil || current.kind != "Video")
                        .accessibilityLabel(isPlaying ? "Pause wallpaper" : "Play wallpaper")
                    Button {
                        if let display { engine.next(on: display) }
                    } label: { Image(systemName: "forward.end.fill") }
                        .disabled(display == nil || library.items.isEmpty)
                        .accessibilityLabel("Next wallpaper on this display")
                }
                .buttonStyle(.plain).font(.title3).frame(maxWidth: .infinity)
            } else {
                ContentUnavailableView("No wallpaper", systemImage: "photo", description: Text("Choose a wallpaper for this display in Studio."))
                    .foregroundStyle(.white)
            }
        }
        .padding(16).foregroundStyle(.white).desktopWidgetSurface()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Studio wallpaper playback on this display")
    }

    @ViewBuilder
    private func wallpaperArt(_ item: Wallpaper) -> some View {
        if let url = library.poster(for: item) ?? (item.kind == "Still" ? library.file(for: item) : nil),
           let image = NSImage(contentsOf: url) {
            Image(nsImage: image).resizable().scaledToFill()
                .frame(width: 64, height: 56).clipShape(RoundedRectangle(cornerRadius: 7))
                .accessibilityHidden(true)
        } else {
            RoundedRectangle(cornerRadius: 7).fill(.white.opacity(0.12))
                .frame(width: 64, height: 56)
                .overlay { Image(systemName: item.kind == "Video" ? "play.rectangle" : "photo").foregroundStyle(.white.opacity(0.7)) }
                .accessibilityHidden(true)
        }
    }
}

private struct DesktopClockWidget: View {
    @ObservedObject var sampling: DesktopWidgetSamplingHub

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(sampling.minute, format: .dateTime.weekday(.wide).month(.abbreviated).day()).font(.caption.weight(.medium)).foregroundStyle(.white.opacity(0.76))
            Text(sampling.second, format: .dateTime.hour().minute()).font(.system(size: 48, weight: .light, design: .rounded)).monospacedDigit()
            Text("Local time").font(.caption).foregroundStyle(.white.opacity(0.65))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .padding(18).foregroundStyle(.white).desktopWidgetSurface()
        .accessibilityElement(children: .combine).accessibilityLabel("Clock and date")
    }
}

private struct DesktopCalendarWidget: View {
    @ObservedObject var sampling: DesktopWidgetSamplingHub

    private var days: [Date?] {
        let calendar = Calendar.current
        let start = calendar.dateInterval(of: .month, for: sampling.minute)?.start ?? sampling.minute
        let weekday = calendar.component(.weekday, from: start) - calendar.firstWeekday
        let leading = (weekday + 7) % 7
        let count = calendar.range(of: .day, in: .month, for: start)?.count ?? 30
        return Array(repeating: nil, count: leading) + (1...count).compactMap { calendar.date(byAdding: .day, value: $0 - 1, to: start) }.map(Optional.some)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(sampling.minute, format: .dateTime.month(.wide).year()).font(.headline)
            let symbols = Calendar.current.veryShortWeekdaySymbols
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 7), spacing: 5) {
                ForEach(Array(symbols.enumerated()), id: \.offset) { _, symbol in Text(symbol).font(.caption2).foregroundStyle(.white.opacity(0.6)) }
                ForEach(Array(days.enumerated()), id: \.offset) { _, date in
                    if let date {
                        Text(date, format: .dateTime.day()).font(.caption.monospacedDigit())
                            .foregroundStyle(Calendar.current.isDateInToday(date) ? Color.black : Color.white)
                            .frame(maxWidth: .infinity, minHeight: 19)
                            .background(Calendar.current.isDateInToday(date) ? Color.white : .clear, in: Circle())
                    } else { Color.clear.frame(height: 19) }
                }
            }
        }
        .padding(16).foregroundStyle(.white).desktopWidgetSurface()
        .accessibilityLabel("Calendar for \(sampling.minute.formatted(.dateTime.month(.wide).year()))")
    }
}

private struct DesktopCountdownWidget: View {
    let widget: DesktopWidgetInstance
    @ObservedObject var manager: DesktopWidgetManager
    @ObservedObject var sampling: DesktopWidgetSamplingHub

    private var target: Date {
        Date(timeIntervalSince1970: Double(widget.configuration["targetEpoch"] ?? "") ?? Date.now.addingTimeInterval(7 * 86_400).timeIntervalSince1970)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("COUNTDOWN").font(.caption2.weight(.semibold)).tracking(1.2).foregroundStyle(.white.opacity(0.7))
            Text("\(max(0, Calendar.current.dateComponents([.day], from: sampling.minute, to: target).day ?? 0))")
                .font(.system(size: 48, weight: .light, design: .rounded)).monospacedDigit()
            Text("days remaining").font(.caption).foregroundStyle(.white.opacity(0.78))
            if manager.isEditing {
                DatePicker("Target", selection: Binding(get: { target }, set: { date in
                    var values = widget.configuration
                    values["targetEpoch"] = String(date.timeIntervalSince1970)
                    manager.updateConfiguration(values, for: widget.id)
                }), displayedComponents: .date).datePickerStyle(.compact)
            }
            Spacer(minLength: 0)
        }
        .padding(18).foregroundStyle(.white).desktopWidgetSurface()
    }
}

private struct DesktopFocusTimerWidget: View {
    let widget: DesktopWidgetInstance
    @ObservedObject var manager: DesktopWidgetManager
    @ObservedObject var sampling: DesktopWidgetSamplingHub

    private var duration: TimeInterval { (Double(widget.configuration["durationMinutes"] ?? "25") ?? 25) * 60 }
    private var end: Date? { widget.configuration["endEpoch"].flatMap(Double.init).map(Date.init(timeIntervalSince1970:)) }
    private var pausedRemaining: TimeInterval? { widget.configuration["pausedRemaining"].flatMap(Double.init) }
    private var remaining: TimeInterval {
        if let end { return max(0, end.timeIntervalSince(sampling.second)) }
        return max(0, pausedRemaining ?? duration)
    }
    private var controlTitle: String {
        if end != nil && remaining > 0 { "Pause" }
        else if pausedRemaining != nil && remaining > 0 { "Resume" }
        else if end != nil || pausedRemaining != nil { "Start again" }
        else { "Start" }
    }
    private var timeLabel: String { String(format: "%02d:%02d", Int(remaining) / 60, Int(remaining) % 60) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("FOCUS").font(.caption2.weight(.semibold)).tracking(1.2).foregroundStyle(.white.opacity(0.7))
            Text(timeLabel).font(.system(size: 46, weight: .light, design: .rounded)).monospacedDigit()
            HStack {
                Button(controlTitle) {
                    var values = widget.configuration
                    if end != nil && remaining > 0 {
                        values["pausedRemaining"] = String(remaining)
                        values.removeValue(forKey: "endEpoch")
                    } else {
                        let nextDuration = remaining > 0 && pausedRemaining != nil ? remaining : duration
                        values["endEpoch"] = String(sampling.second.addingTimeInterval(nextDuration).timeIntervalSince1970)
                        values.removeValue(forKey: "pausedRemaining")
                    }
                    manager.updateConfiguration(values, for: widget.id)
                }
                .buttonStyle(.borderedProminent)
                if manager.isEditing {
                    Stepper("\(Int(duration / 60)) min", value: Binding(get: { Int(duration / 60) }, set: { minutes in
                        var values = widget.configuration
                        values["durationMinutes"] = String(minutes)
                        values.removeValue(forKey: "endEpoch")
                        values.removeValue(forKey: "pausedRemaining")
                        manager.updateConfiguration(values, for: widget.id)
                    }), in: 1...120).labelsHidden()
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(18).foregroundStyle(.white).desktopWidgetSurface()
    }
}

private struct DesktopNotesWidget: View {
    let widget: DesktopWidgetInstance
    @ObservedObject var manager: DesktopWidgetManager
    @State private var draft = ""
    @State private var saveTask: Task<Void, Never>?

    private var text: Binding<String> {
        Binding(get: { draft }, set: { value in
            draft = String(value.prefix(2_000))
            saveTask?.cancel()
            let content = draft
            saveTask = Task { @MainActor in
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                persist(content)
            }
        })
    }

    private func persist(_ value: String) {
            var configuration = widget.configuration
            configuration["text"] = String(value.prefix(2_000))
            manager.updateConfiguration(configuration, for: widget.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("NOTE", systemImage: "note.text").font(.caption2.weight(.semibold)).tracking(1)
            TextEditor(text: text).scrollContentBackground(.hidden).font(.body)
                .accessibilityLabel("Desktop note")
        }
        .padding(14).foregroundStyle(.white).desktopWidgetSurface()
        .onAppear { draft = widget.configuration["text"] ?? "" }
        .onChange(of: widget.configuration["text"]) { _, value in
            guard let value, value != draft else { return }
            draft = value
        }
        .onDisappear {
            saveTask?.cancel()
            persist(draft)
        }
    }
}

private struct DesktopWorldClockWidget: View {
    let widget: DesktopWidgetInstance
    @ObservedObject var manager: DesktopWidgetManager
    @ObservedObject var sampling: DesktopWidgetSamplingHub

    private var zones: [String] {
        let configured = (widget.configuration["zones"] ?? "America/New_York, Europe/London, Asia/Tokyo")
            .split(separator: ",").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { TimeZone(identifier: $0) != nil }
        return Array(configured.prefix(6))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("WORLD CLOCK").font(.caption2.weight(.semibold)).tracking(1.1).foregroundStyle(.white.opacity(0.7))
            ForEach(zones, id: \.self) { identifier in
                if let zone = TimeZone(identifier: identifier) {
                    HStack {
                        Text(identifier.split(separator: "/").last.map(String.init)?.replacingOccurrences(of: "_", with: " ") ?? identifier)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text(clockTime(in: zone))
                            .monospacedDigit().font(.system(.title3, design: .rounded).weight(.light))
                    }
                }
            }
            if manager.isEditing {
                TextField("IANA zones, comma separated", text: Binding(
                    get: { widget.configuration["zones"] ?? "America/New_York, Europe/London, Asia/Tokyo" },
                    set: { value in var values = widget.configuration; values["zones"] = String(value.prefix(300)); manager.updateConfiguration(values, for: widget.id) }
                )).textFieldStyle(.roundedBorder)
            }
        }
        .padding(16).foregroundStyle(.white).desktopWidgetSurface()
        .accessibilityElement(children: .contain).accessibilityLabel("World clock")
    }

    private func clockTime(in zone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = zone
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: sampling.minute)
    }
}

private struct DesktopWeatherWidget: View {
    let widget: DesktopWidgetInstance
    @ObservedObject var manager: DesktopWidgetManager
    @AppStorage("studio.weatherTermsAcceptedVersion") private var acceptedTermsVersion = ""
    @AppStorage("studio.weatherContact") private var contactEmail = ""

    private var state: DesktopWeatherState? { manager.weather.states[widget.id] }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Label("WEATHER", systemImage: "cloud.sun.fill").font(.caption2.weight(.semibold)).tracking(1)
                Spacer(minLength: 4)
                if let location = widget.configuration["locationName"], !location.isEmpty {
                    Text(location).font(.caption).lineLimit(1).foregroundStyle(.white.opacity(0.72))
                }
            }
            forecastContent
            if manager.isEditing {
                Divider().overlay(.white.opacity(0.2))
                TextField("Place name", text: setting("locationName"))
                    .textFieldStyle(.roundedBorder).accessibilityLabel("Weather location name")
                HStack {
                    TextField("Latitude", text: setting("latitude")).textFieldStyle(.roundedBorder).accessibilityLabel("Weather latitude")
                    TextField("Longitude", text: setting("longitude")).textFieldStyle(.roundedBorder).accessibilityLabel("Weather longitude")
                }
                Toggle("I’ve read and accept the MET Norway API terms", isOn: Binding(
                    get: { acceptedTermsVersion == DesktopWeatherSampler.requiredTermsVersion },
                    set: { acceptedTermsVersion = $0 ? DesktopWeatherSampler.requiredTermsVersion : "" }
                ))
                    .font(.caption2).toggleStyle(.checkbox)
                TextField("Maintainer contact email", text: $contactEmail)
                    .textFieldStyle(.roundedBorder).accessibilityLabel("Weather API contact email")
                Text("Studio sends this email and coordinates rounded to 0.01° to MET Norway. No GPS is used.")
                    .font(.caption2).foregroundStyle(.white.opacity(0.68)).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            Link("Data from MET Norway · CC BY 4.0", destination: URL(string: "https://api.met.no/doc/License.html")!)
                .font(.caption2).foregroundStyle(.white.opacity(0.72))
        }
        .padding(15).foregroundStyle(.white).desktopWidgetSurface()
        .onChange(of: acceptedTermsVersion) { _, _ in manager.windowConfigurationChanged(widget) }
        .onChange(of: contactEmail) { _, _ in manager.windowConfigurationChanged(widget) }
    }

    @ViewBuilder
    private var forecastContent: some View {
        if acceptedTermsVersion != DesktopWeatherSampler.requiredTermsVersion {
            VStack(alignment: .leading, spacing: 6) {
                Text("Weather is off until you accept the data provider’s terms.").font(.caption)
                Link("Read MET Norway API terms", destination: URL(string: "https://api.met.no/doc/TermsOfService")!)
                    .font(.caption).foregroundStyle(.white.opacity(0.78))
            }
        } else {
            switch state {
            case .ready(let forecast, let updatedAt, let staleMessage):
                HStack(alignment: .center, spacing: 12) {
                    Image(systemName: weatherSymbol(forecast.symbolCode))
                        .symbolRenderingMode(.hierarchical).font(.system(size: 42, weight: .light))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(String(format: "%.0f°", forecast.temperatureCelsius))
                            .font(.system(size: 38, weight: .light, design: .rounded)).monospacedDigit()
                        if let apparent = forecast.apparentTemperatureCelsius {
                            Text("Feels like \(String(format: "%.0f°", apparent)) C").font(.caption2).foregroundStyle(.white.opacity(0.7))
                        }
                    }
                }
                if let precipitation = forecast.precipitationProbabilityPercent {
                    Label("\(Int(precipitation.rounded()))% precipitation · \(String(format: "%.1f", forecast.precipitationMillimeters ?? 0)) mm", systemImage: "drop.fill")
                        .font(.caption).lineLimit(1)
                }
                HStack(spacing: 12) {
                    if let wind = forecast.windSpeedMetersPerSecond { Label("\(String(format: "%.0f", wind)) m/s", systemImage: "wind") }
                    if let humidity = forecast.relativeHumidityPercent { Label("\(Int(humidity.rounded()))%", systemImage: "humidity.fill") }
                }.font(.caption2).foregroundStyle(.white.opacity(0.76))
                Text("Forecast \(forecast.time.formatted(date: .omitted, time: .shortened)) · retrieved \(updatedAt, style: .relative) ago")
                    .font(.caption2).foregroundStyle(.white.opacity(0.62)).lineLimit(1)
                if let staleMessage { Text(staleMessage).font(.caption2).foregroundStyle(.orange) }
            case .loading:
                ProgressView("Loading forecast…").font(.caption)
            case .unavailable(let message):
                Text(message).font(.caption).foregroundStyle(.white.opacity(0.74)).fixedSize(horizontal: false, vertical: true)
                if contactEmail.isEmpty { Text("Enter a maintainer contact email while editing.").font(.caption2).foregroundStyle(.white.opacity(0.68)) }
            case nil:
                Text("Add a place and coordinates in Edit layout.").font(.caption).foregroundStyle(.white.opacity(0.74))
            }
        }
    }

    private func setting(_ key: String) -> Binding<String> {
        Binding(get: { widget.configuration[key] ?? "" }, set: { value in
            var configuration = widget.configuration
            configuration[key] = String(value.prefix(80))
            manager.updateConfiguration(configuration, for: widget.id)
        })
    }

    private func weatherSymbol(_ code: String?) -> String {
        guard let code else { return "cloud.sun.fill" }
        if code.contains("thunder") { return "cloud.bolt.rain.fill" }
        if code.contains("snow") { return "cloud.snow.fill" }
        if code.contains("sleet") { return "cloud.sleet.fill" }
        if code.contains("rain") || code.contains("shower") { return "cloud.rain.fill" }
        if code.contains("fog") { return "cloud.fog.fill" }
        if code.contains("clear") { return code.contains("night") ? "moon.stars.fill" : "sun.max.fill" }
        if code.contains("cloudy") { return "cloud.fill" }
        return "cloud.sun.fill"
    }
}

private struct DesktopSunMoonWidget: View {
    let widget: DesktopWidgetInstance
    @ObservedObject var manager: DesktopWidgetManager
    @ObservedObject var sampling: DesktopWidgetSamplingHub

    private var latitude: Double? { widget.configuration["latitude"].flatMap(Double.init).flatMap { (-90...90).contains($0) ? $0 : nil } }
    private var longitude: Double? { widget.configuration["longitude"].flatMap(Double.init).flatMap { (-180...180).contains($0) ? $0 : nil } }
    private var timeZone: TimeZone { TimeZone(identifier: widget.configuration["timeZone"] ?? "") ?? .current }
    private var snapshot: DesktopSunMoonSnapshot? {
        guard let latitude, let longitude else { return nil }
        return DesktopSunMoonCalculator.snapshot(for: sampling.minute, latitude: latitude, longitude: longitude, timeZone: timeZone)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("SUN & MOON", systemImage: "moon.stars.fill").font(.caption2.weight(.semibold)).tracking(1)
            if let snapshot {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: moonSymbol(snapshot.lunarPhase))
                    Text(snapshot.lunarPhase).font(.title3.weight(.medium))
                }
                Text("\(Int((snapshot.lunarIllumination * 100).rounded()))% illuminated")
                    .font(.caption).foregroundStyle(.white.opacity(0.72))
                Divider().overlay(.white.opacity(0.2))
                if let sunrise = snapshot.sunrise, let sunset = snapshot.sunset {
                    Label("Sunrise  \(clockTime(sunrise))", systemImage: "sunrise.fill")
                    Label("Sunset  \(clockTime(sunset))", systemImage: "sunset.fill")
                } else {
                    Text("Sunrise and sunset are unavailable for this date at this latitude.")
                        .font(.caption).foregroundStyle(.white.opacity(0.72))
                }
            } else {
                Text("Add coordinates to see local sunrise, sunset and moon phase.")
                    .font(.caption).foregroundStyle(.white.opacity(0.72))
            }
            if manager.isEditing {
                HStack {
                    coordinateField("Latitude", key: "latitude", example: "37.77")
                    coordinateField("Longitude", key: "longitude", example: "-122.42")
                }
                TextField("Time zone (IANA ID)", text: setting("timeZone", fallback: TimeZone.current.identifier))
                    .textFieldStyle(.roundedBorder)
            }
            Spacer(minLength: 0)
        }
        .padding(15).foregroundStyle(.white).desktopWidgetSurface()
        .accessibilityElement(children: .contain).accessibilityLabel("Sun and Moon")
    }

    private func coordinateField(_ title: String, key: String, example: String) -> some View {
        TextField(example, text: setting(key, fallback: ""))
            .textFieldStyle(.roundedBorder).accessibilityLabel(title)
    }

    private func setting(_ key: String, fallback: String) -> Binding<String> {
        Binding(get: { widget.configuration[key] ?? fallback }, set: { value in
            var values = widget.configuration
            values[key] = String(value.prefix(80))
            manager.updateConfiguration(values, for: widget.id)
        })
    }

    private func clockTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = timeZone
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    private func moonSymbol(_ phase: String) -> String {
        switch phase {
        case "New Moon": "moonphase.new.moon"
        case "Waxing Crescent": "moonphase.waxing.crescent"
        case "First Quarter": "moonphase.first.quarter"
        case "Waxing Gibbous": "moonphase.waxing.gibbous"
        case "Full Moon": "moonphase.full.moon"
        case "Waning Gibbous": "moonphase.waning.gibbous"
        case "Last Quarter": "moonphase.last.quarter"
        default: "moonphase.waning.crescent"
        }
    }
}

private struct DesktopTasksWidget: View {
    let widget: DesktopWidgetInstance
    @ObservedObject var manager: DesktopWidgetManager
    @State private var draft = ""

    private var tasks: [DesktopTaskItem] {
        guard let raw = widget.configuration["tasks"], let data = raw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([DesktopTaskItem].self, from: data) else { return [] }
        return Array(decoded.prefix(12))
    }

    private func save(_ tasks: [DesktopTaskItem]) {
        var bounded = Array(tasks.prefix(12))
        guard var data = try? JSONEncoder().encode(bounded) else { return }
        while data.count > 1_900, !bounded.isEmpty {
            bounded.removeLast()
            guard let reduced = try? JSONEncoder().encode(bounded) else { return }
            data = reduced
        }
        guard let raw = String(data: data, encoding: .utf8) else { return }
        var values = widget.configuration
        values["tasks"] = raw
        manager.updateConfiguration(values, for: widget.id)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("TASKS", systemImage: "checklist").font(.caption2.weight(.semibold)).tracking(1)
            ForEach(tasks) { task in
                Button {
                    var changed = tasks
                    guard let index = changed.firstIndex(where: { $0.id == task.id }) else { return }
                    changed[index].isComplete.toggle()
                    save(changed)
                } label: {
                    Label(task.title, systemImage: task.isComplete ? "checkmark.circle.fill" : "circle")
                        .strikethrough(task.isComplete).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(.plain).help(task.isComplete ? "Mark incomplete" : "Mark complete")
            }
            HStack(spacing: 6) {
                TextField("Add a task", text: $draft).textFieldStyle(.roundedBorder)
                    .onSubmit(addTask).accessibilityLabel("New task")
                Button(action: addTask) { Image(systemName: "plus.circle.fill") }.disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || tasks.count >= 12)
            }
            Spacer(minLength: 0)
        }
        .padding(14).foregroundStyle(.white).desktopWidgetSurface()
    }

    private func addTask() {
        let title = String(draft.trimmingCharacters(in: .whitespacesAndNewlines).prefix(50))
        guard !title.isEmpty, tasks.count < 12 else { return }
        save(tasks + [DesktopTaskItem(id: UUID(), title: title, isComplete: false)])
        draft = ""
    }
}

private struct DesktopAppLauncherWidget: View {
    let widget: DesktopWidgetInstance
    @ObservedObject var manager: DesktopWidgetManager
    @State private var launchError: String?

    private var apps: [DesktopLaunchItem] {
        guard let raw = widget.configuration["apps"], let data = raw.data(using: .utf8),
              let decoded = try? JSONDecoder().decode([DesktopLaunchItem].self, from: data) else { return [] }
        return Array(decoded.prefix(8))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Label("APP LAUNCHER", systemImage: "square.grid.2x2").font(.caption2.weight(.semibold)).tracking(0.9)
            if apps.isEmpty {
                Text("Add apps you use often.").font(.caption).foregroundStyle(.white.opacity(0.7))
            }
            ForEach(apps) { app in
                Button {
                    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleIdentifier),
                          NSWorkspace.shared.open(url) else {
                        launchError = "\(app.name) is unavailable. Remove it and add the app again."
                        return
                    }
                    launchError = nil
                } label: {
                    Label(app.name, systemImage: "app.fill").lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                }.buttonStyle(.plain)
            }
            if manager.isEditing {
                Button { chooseApplication() } label: { Label("Add application…", systemImage: "plus") }
                    .buttonStyle(.bordered).disabled(apps.count >= 8)
                if !apps.isEmpty {
                    Button("Remove last") { save(Array(apps.dropLast())) }.buttonStyle(.plain).font(.caption)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14).foregroundStyle(.white).desktopWidgetSurface()
        .alert("Couldn’t open application", isPresented: Binding(get: { launchError != nil }, set: { if !$0 { launchError = nil } })) {
            Button("OK", role: .cancel) { launchError = nil }
        } message: { Text(launchError ?? "") }
    }

    private func chooseApplication() {
        let panel = NSOpenPanel()
        panel.title = "Choose an application"
        panel.message = "Choose an app to add to this launcher."
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK, let url = panel.url,
              let bundleID = Bundle(url: url)?.bundleIdentifier else { return }
        guard !apps.contains(where: { $0.bundleIdentifier == bundleID }) else { return }
        let item = DesktopLaunchItem(id: UUID(), name: String(url.deletingPathExtension().lastPathComponent.prefix(40)), bundleIdentifier: bundleID)
        save(apps + [item])
    }

    private func save(_ apps: [DesktopLaunchItem]) {
        guard let data = try? JSONEncoder().encode(Array(apps.prefix(8))), let raw = String(data: data, encoding: .utf8), raw.count <= 1_900 else { return }
        var values = widget.configuration
        values["apps"] = raw
        manager.updateConfiguration(values, for: widget.id)
    }
}

private struct DesktopDeveloperStatusWidget: View {
    let widget: DesktopWidgetInstance
    @ObservedObject var manager: DesktopWidgetManager
    @State private var setupError: String?

    private var repositoryName: String? { widget.configuration["repositoryName"] }
    private var repositoryID: UUID? { widget.configuration["repositoryID"].flatMap(UUID.init(uuidString:)) }
    private var snapshot: DesktopGitStatusSnapshot? { manager.developerStatus.snapshots[widget.id] }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("DEVELOPER STATUS", systemImage: "chevron.left.forwardslash.chevron.right")
                .font(.caption2.weight(.semibold)).tracking(0.8)
            if let repositoryName {
                Text(repositoryName).font(.headline).lineLimit(1)
                if let snapshot {
                    if let error = snapshot.error {
                        Label(error, systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange)
                    } else {
                        Label(snapshot.branch, systemImage: "arrow.branch").lineLimit(1)
                        Label(snapshot.changedFiles == 0 ? "No tracked edits" : "\(snapshot.changedFiles) tracked change\(snapshot.changedFiles == 1 ? "" : "s")",
                              systemImage: snapshot.isClean ? "checkmark.circle" : "circle.dashed")
                    }
                    Text("Updated \(snapshot.sampledAt, style: .relative) ago")
                        .font(.caption2).foregroundStyle(.white.opacity(0.6))
                } else {
                    ProgressView("Reading repository").font(.caption)
                }
            } else {
                Text("Choose one Git repository to show its current branch and tracked changes.")
                    .font(.caption).foregroundStyle(.white.opacity(0.72))
            }
            Button(repositoryName == nil ? "Choose repository…" : "Change repository…", systemImage: "folder") {
                chooseRepository()
            }.buttonStyle(.bordered)
            Spacer(minLength: 0)
        }
        .padding(15).foregroundStyle(.white).desktopWidgetSurface()
        .alert("Couldn’t add repository", isPresented: Binding(get: { setupError != nil }, set: { if !$0 { setupError = nil } })) {
            Button("OK", role: .cancel) { setupError = nil }
        } message: { Text(setupError ?? "") }
    }

    private func chooseRepository() {
        let panel = NSOpenPanel()
        panel.title = "Choose a Git repository"
        panel.message = "Studio reads branch and tracked-change status only. Untracked files are not listed."
        panel.allowedContentTypes = [.folder]
        panel.allowsMultipleSelection = false
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        guard panel.runModal() == .OK, let folder = panel.url else { return }
        guard FileManager.default.fileExists(atPath: folder.appendingPathComponent(".git").path) else {
            setupError = "That folder is not a Git working copy. Choose a folder containing a .git entry."
            return
        }
        do {
            let bookmark = try folder.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil)
            let store = DesktopRepositoryBookmarkStore(root: DesktopRepositoryBookmarkStore.applicationSupportRoot)
            let priorID = repositoryID
            let id = UUID()
            try store.save(bookmark, for: id)
            var configuration = widget.configuration
            configuration["repositoryID"] = id.uuidString
            configuration["repositoryName"] = String(folder.lastPathComponent.prefix(80))
            manager.updateConfiguration(configuration, for: widget.id)
            guard let savedWidget = manager.widget(widget.id), savedWidget.configuration["repositoryID"] == id.uuidString else {
                store.remove(for: id)
                setupError = manager.persistenceError ?? "Studio couldn’t save this repository selection."
                return
            }
            if let priorID { store.remove(for: priorID) }
            manager.windowConfigurationChanged(savedWidget)
            setupError = nil
        } catch {
            setupError = "Studio couldn’t save access to that folder: \(error.localizedDescription)"
        }
    }
}

private struct DesktopPhotoFrameWidget: View {
    let widget: DesktopWidgetInstance
    @ObservedObject var manager: DesktopWidgetManager
    @ObservedObject var library: Library

    private var images: [Wallpaper] { library.items.filter { $0.kind == "Still" } }
    private var selected: Wallpaper? {
        if let id = widget.configuration["wallpaperID"].flatMap(UUID.init(uuidString:)), let item = images.first(where: { $0.id == id }) { return item }
        return images.first(where: \.isFavorite) ?? images.first
    }

    var body: some View {
        Group {
            if let item = selected, let image = downsample(item) {
                Image(decorative: image, scale: 1).resizable().scaledToFill()
                    .overlay(alignment: .bottomLeading) {
                        Text(item.name).font(.caption.weight(.medium)).lineLimit(1).padding(.horizontal, 9).padding(.vertical, 5)
                            .background(.black.opacity(0.55), in: Capsule()).padding(10)
                    }
                    .clipped()
                    .overlay(alignment: .topTrailing) {
                        if manager.isEditing {
                            Menu {
                                ForEach(images) { choice in
                                    Button(choice.name) { var config = widget.configuration; config["wallpaperID"] = choice.id.uuidString; manager.updateConfiguration(config, for: widget.id) }
                                }
                            } label: { Image(systemName: "photo.badge.gearshape").padding(8).background(.black.opacity(0.5), in: Circle()) }
                            .menuStyle(.borderlessButton).padding(8)
                        }
                    }
                    .accessibilityLabel("Photo frame: \(item.name)")
            } else {
                ContentUnavailableView("No still images", systemImage: "photo", description: Text("Import an image into My Library to use it here."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity).desktopWidgetSurface()
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private func downsample(_ item: Wallpaper) -> CGImage? {
        let url = library.poster(for: item) ?? library.file(for: item)
        if let cached = DesktopPhotoCache.images.object(forKey: url.path as NSString) { return cached.image }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0,
              let properties = CGImageSourceCopyProperties(source, nil) as? [CFString: Any] else { return nil }
        let primaryIndex = ImageSourcePrimaryIndex.resolve(imageCount: CGImageSourceGetCount(source), properties: properties)
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, primaryIndex, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: 1200,
            kCGImageSourceCreateThumbnailWithTransform: true
        ] as CFDictionary) else { return nil }
        DesktopPhotoCache.images.setObject(DesktopPhotoCache.ImageBox(image), forKey: url.path as NSString,
                                           cost: image.bytesPerRow * image.height)
        return image
    }
}

@MainActor
private enum DesktopPhotoCache {
    final class ImageBox: NSObject {
        let image: CGImage
        init(_ image: CGImage) { self.image = image }
    }
    static let images: NSCache<NSString, ImageBox> = {
        let cache = NSCache<NSString, ImageBox>()
        cache.countLimit = 24
        cache.totalCostLimit = 48 * 1_024 * 1_024
        return cache
    }()
}

private struct DesktopDailyInspirationWidget: View {
    @ObservedObject var sampling: DesktopWidgetSamplingHub
    private let lines = [
        "Make room for what matters.", "Small steps still move you forward.", "A quieter desk can make space for a clearer thought.",
        "Begin where you are.", "Attention is a resource. Spend it with care.", "Leave a little time for wonder.",
        "The next useful thing is enough for now.", "Good work grows from steady attention.", "Take the view one moment at a time.",
        "Rest is part of the rhythm."
    ]
    private var todayLine: String {
        let day = Calendar(identifier: .gregorian).ordinality(of: .day, in: .era, for: sampling.minute) ?? 0
        return lines[day % lines.count]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("DAILY INSPIRATION", systemImage: "sparkle").font(.caption2.weight(.semibold)).tracking(0.8).foregroundStyle(.white.opacity(0.7))
            Text(todayLine).font(.system(.title2, design: .serif)).fixedSize(horizontal: false, vertical: true)
            Text("Studio").font(.caption).foregroundStyle(.white.opacity(0.68))
            Spacer(minLength: 0)
        }
        .padding(18).foregroundStyle(.white).desktopWidgetSurface()
        .accessibilityElement(children: .combine).accessibilityLabel("Daily inspiration: \(todayLine), by Studio")
    }
}

private struct DesktopAudioVisualizerWidget: View {
    let widgetID: UUID
    @ObservedObject var sampler: DesktopAudioVisualizerSampler
    @Environment(\.desktopWidgetTheme) private var theme

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "waveform")
                    .foregroundStyle(theme.accent)
                Text("Audio Visualiser").font(.headline)
                Spacer()
                if sampler.state == .running {
                    Circle().fill(.green).frame(width: 7, height: 7)
                    Text("LIVE").font(.system(size: 9, weight: .bold, design: .rounded)).foregroundStyle(.secondary)
                }
            }

            if sampler.state == .running {
                HStack(alignment: .center, spacing: 4) {
                    ForEach(0..<20, id: \.self) { index in
                        let distance = abs(Double(index) - 9.5) / 9.5
                        let shape = 0.22 + 0.78 * (1 - distance)
                        Capsule()
                            .fill(theme.accent.gradient)
                            .frame(maxWidth: .infinity)
                            .frame(height: max(5, 64 * CGFloat(sampler.level) * shape))
                    }
                }
                .frame(height: 68)
                .accessibilityElement()
                .accessibilityLabel("Microphone input level")
                .accessibilityValue("\(Int(sampler.level * 100)) percent")
                Button("Stop") { sampler.stop(for: widgetID) }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            } else {
                VStack(spacing: 8) {
                    switch sampler.state {
                    case .requestingPermission:
                        ProgressView().controlSize(.small)
                        Text("Waiting for microphone permission…").font(.caption)
                    case .permissionDenied:
                        Text("Allow microphone access in System Settings → Privacy & Security → Microphone.")
                            .font(.caption).multilineTextAlignment(.center).foregroundStyle(.secondary)
                    case .unavailable:
                        Text("No microphone input is available on this Mac.")
                            .font(.caption).multilineTextAlignment(.center).foregroundStyle(.secondary)
                    case .failed(let message):
                        Text("Audio input couldn’t start: \(message)")
                            .font(.caption).multilineTextAlignment(.center).foregroundStyle(.secondary)
                    case .idle, .running:
                        Text("Reads microphone level locally. Audio is not saved or transmitted.")
                            .font(.caption).multilineTextAlignment(.center).foregroundStyle(.secondary)
                    }
                    Button(sampler.state == .permissionDenied ? "Try Again" : "Start Visualiser") {
                        sampler.start(for: widgetID)
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(sampler.state == .requestingPermission)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .desktopWidgetSurface()
        .onDisappear { sampler.stop(for: widgetID) }
    }
}

private struct DesktopSystemWidget: View {
    let kind: DesktopWidgetKind
    @ObservedObject var sampler: DesktopSystemMetricsSampler

    private var snapshot: DesktopSystemSnapshot { sampler.snapshot }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(kind.title.uppercased(), systemImage: symbol)
                .font(.caption2.weight(.semibold)).tracking(1).foregroundStyle(.white.opacity(0.72))
            switch kind {
            case .cpuMonitor: cpuView
            case .memoryMonitor: memoryView
            case .networkMonitor: networkView
            case .storageMonitor: storageView
            case .batteryPower: batteryView
            default: EmptyView()
            }
            Spacer(minLength: 0)
            if snapshot.isLowPowerMode || snapshot.thermalState != .nominal || snapshot.memoryPressure != .normal {
                HStack(spacing: 5) {
                    if snapshot.isLowPowerMode { Label("Low Power", systemImage: "leaf") }
                    if snapshot.thermalState != .nominal { Text(snapshot.thermalState.title) }
                    if snapshot.memoryPressure == .warning { Text("Memory pressure") }
                    if snapshot.memoryPressure == .critical { Text("Critical memory pressure") }
                }.font(.caption2).foregroundStyle(.white.opacity(0.64))
            }
            Text("Updated every \(Int(snapshot.samplingInterval))s")
                .font(.caption2).foregroundStyle(.white.opacity(0.54))
        }
        .padding(16).foregroundStyle(.white).desktopWidgetSurface()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(kind.title), sampled every \(Int(snapshot.samplingInterval)) seconds")
    }

    private var symbol: String {
        switch kind {
        case .cpuMonitor: "cpu"
        case .memoryMonitor: "memorychip"
        case .networkMonitor: "network"
        case .storageMonitor: "internaldrive"
        case .batteryPower: "battery.100percent"
        default: "chart.bar"
        }
    }

    private var cpuView: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(snapshot.systemCPUPercent.map { String(format: "%.0f%%", $0) } ?? "Measuring")
                .font(.system(size: 38, weight: .light, design: .rounded)).monospacedDigit()
            Text("System-wide processor use").font(.caption).foregroundStyle(.white.opacity(0.68))
            if let percent = snapshot.systemCPUPercent { ProgressView(value: percent, total: 100).tint(Color(red: 0.70, green: 0.78, blue: 0.61)) }
        }
    }

    private var memoryView: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(snapshot.activeMemoryBytes.map(Self.memoryLabel) ?? "Measuring")
                .font(.system(size: 30, weight: .light, design: .rounded)).monospacedDigit()
            Text("Active + wired + compressed · system-wide").font(.caption).foregroundStyle(.white.opacity(0.68)).lineLimit(2)
            if let bytes = snapshot.activeMemoryBytes, snapshot.physicalMemoryBytes > 0 {
                ProgressView(value: min(Double(bytes) / Double(snapshot.physicalMemoryBytes), 1), total: 1)
                    .tint(Color(red: 0.70, green: 0.78, blue: 0.61))
            }
        }
    }

    private var networkView: some View {
        VStack(alignment: .leading, spacing: 11) {
            networkLine("Download", symbol: "arrow.down", rate: snapshot.receiveBytesPerSecond)
            networkLine("Upload", symbol: "arrow.up", rate: snapshot.sendBytesPerSecond)
            Text("Physical Ethernet interfaces · rolling sample")
                .font(.caption2).foregroundStyle(.white.opacity(0.62)).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func networkLine(_ title: String, symbol: String, rate: Double?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: symbol).font(.caption)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption).foregroundStyle(.white.opacity(0.68))
                Text(rate.map { "\(Self.memoryLabel(UInt64(max(0, $0))))/s" } ?? "Measuring")
                    .font(.system(size: 23, weight: .light, design: .rounded)).monospacedDigit()
            }
        }
    }

    private var storageView: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(snapshot.volumeFreeBytes.map(Self.memoryLabel) ?? "Unavailable")
                .font(.system(size: 31, weight: .light, design: .rounded)).monospacedDigit()
            Text("Available on Studio’s Application Support volume").font(.caption).foregroundStyle(.white.opacity(0.68)).lineLimit(2)
            if let free = snapshot.volumeFreeBytes, let total = snapshot.volumeTotalBytes, total > 0 {
                ProgressView(value: Double(total - min(free, total)), total: Double(total))
                    .tint(Color(red: 0.70, green: 0.78, blue: 0.61))
            }
        }
    }

    private var batteryView: some View {
        VStack(alignment: .leading, spacing: 7) {
            if let percent = snapshot.batteryPercent {
                Text(String(format: "%.0f%%", percent)).font(.system(size: 42, weight: .light, design: .rounded)).monospacedDigit()
                Label(snapshot.isCharging == true ? "Charging" : "On battery", systemImage: snapshot.isCharging == true ? "bolt.fill" : "battery.75percent")
                    .font(.caption).foregroundStyle(.white.opacity(0.72))
            } else {
                Text("No battery").font(.title3.weight(.medium))
                Text("This display reports no built-in battery.").font(.caption).foregroundStyle(.white.opacity(0.68))
            }
        }
    }

    private static func memoryLabel(_ bytes: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(min(bytes, UInt64(Int64.max))), countStyle: .memory)
    }
}

private extension ProcessInfo.ThermalState {
    var title: String {
        switch self {
        case .nominal: "Thermal normal"
        case .fair: "Thermal fair"
        case .serious: "Thermal serious"
        case .critical: "Thermal critical"
        @unknown default: "Thermal state unknown"
        }
    }
}

private extension View {
    func desktopWidgetSurface() -> some View {
        modifier(DesktopWidgetSurfaceModifier())
    }
}

private struct DesktopWidgetTheme {
    var background: Color
    var accent: Color

    init(tokens: [String: String]) {
        background = Self.color(tokens["background"], fallback: Color(red: 0.10, green: 0.13, blue: 0.11))
        accent = Self.color(tokens["accent"], fallback: Color(red: 0.63, green: 0.67, blue: 0.55))
    }

    private static func color(_ value: String?, fallback: Color) -> Color {
        guard let value else { return fallback }
        let hex = value.hasPrefix("#") ? String(value.dropFirst()) : value
        guard hex.count == 6, let rgb = UInt64(hex, radix: 16) else { return fallback }
        return Color(.sRGB, red: Double((rgb >> 16) & 0xff) / 255,
                     green: Double((rgb >> 8) & 0xff) / 255,
                     blue: Double(rgb & 0xff) / 255, opacity: 1)
    }
}

private struct DesktopWidgetThemeKey: EnvironmentKey {
    static let defaultValue = DesktopWidgetTheme(tokens: [:])
}

private extension EnvironmentValues {
    var desktopWidgetTheme: DesktopWidgetTheme {
        get { self[DesktopWidgetThemeKey.self] }
        set { self[DesktopWidgetThemeKey.self] = newValue }
    }
}

private struct DesktopWidgetSurfaceModifier: ViewModifier {
    @Environment(\.desktopWidgetTheme) private var theme

    func body(content: Content) -> some View {
        content
            .background(LinearGradient(colors: [theme.accent.opacity(0.34), theme.background], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(theme.accent.opacity(0.27)))
            .shadow(color: .black.opacity(0.16), radius: 14, y: 6)
    }
}

private struct WindowPlacementAccessor: NSViewRepresentable {
    let widget: DesktopWidgetInstance
    @ObservedObject var topology: DisplayTopologyManager
    let frameOverride: CGRect

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeNSView(context: Context) -> NSView { NSView(frame: .zero) }

    func updateNSView(_ view: NSView, context: Context) {
        guard topology.screen(for: widget.displayID) != nil else { return }
        context.coordinator.place(view: view, frame: frameOverride, widgetID: widget.id)
    }

    @MainActor
    final class Coordinator {
        private var lastFrame: NSRect = .zero
        private var lastWidgetID: UUID?
        private weak var lastWindow: NSWindow?

        func place(view: NSView, frame: NSRect, widgetID: UUID) {
            guard let window = view.window else {
                DispatchQueue.main.async { [weak self, weak view] in
                    guard let self, let view else { return }
                    self.place(view: view, frame: frame, widgetID: widgetID)
                }
                return
            }
            let windowChanged = lastWindow !== window
            guard windowChanged || lastWidgetID != widgetID || lastFrame != frame else { return }
            window.styleMask = [.borderless]
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = false
            // Wallpaper windows use desktopIconWindow - 1. Put widgets above
            // Finder's icons and wallpaper while keeping them below normal apps.
            window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
            window.ignoresMouseEvents = false
            window.isMovableByWindowBackground = false
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
            window.isReleasedWhenClosed = false
            window.setFrame(frame, display: false)
            window.orderFrontRegardless()
            lastWindow = window
            lastFrame = frame
            lastWidgetID = widgetID
        }
    }
}
