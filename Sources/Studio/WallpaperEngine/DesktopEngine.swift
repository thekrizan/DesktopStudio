import AppKit
import AVFoundation
import Combine
import CoreGraphics
import OSLog

private final class WallpaperSurfaceView: NSView {
    let playerLayer = AVPlayerLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        playerLayer.videoGravity = .resizeAspectFill
        playerLayer.frame = bounds
        playerLayer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        layer?.addSublayer(playerLayer)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        playerLayer.frame = bounds
    }
}

enum WallpaperPlaybackState: Equatable {
    case unassigned
    case preparing
    case ready
    case playing
    case paused
    case waiting
    case suspended
    case recovering
    case failed

    var isActuallyPlaying: Bool { self == .playing }

    var title: String {
        switch self {
        case .unassigned: "No wallpaper"
        case .preparing: "Preparing"
        case .ready: "Ready"
        case .playing: "Playing"
        case .paused: "Paused"
        case .waiting: "Waiting"
        case .suspended: "Suspended"
        case .recovering: "Recovering"
        case .failed: "Playback failed"
        }
    }
}

enum WallpaperTimeControlState: Equatable {
    case paused
    case waiting
    case playing
}

enum WallpaperPlaybackStateReducer {
    static func resolve(isReady: Bool, hasPresentedFrame: Bool, timeControl: WallpaperTimeControlState) -> WallpaperPlaybackState {
        guard isReady else { return .preparing }
        if timeControl == .playing && !hasPresentedFrame { return .preparing }
        return switch timeControl {
        case .paused: .paused
        case .waiting: .waiting
        case .playing: .playing
        }
    }
}

enum WallpaperPlaybackSummary {
    static func resolve<S: Sequence>(_ rawStates: S) -> String where S.Element == WallpaperPlaybackState {
        let states = rawStates.filter { $0 != .unassigned }
        guard !states.isEmpty else { return "Choose a wallpaper" }
        let counts = Dictionary(grouping: states, by: \.self).mapValues(\.count)
        if counts.count == 1, let state = states.first { return state.title }
        let order: [WallpaperPlaybackState] = [.playing, .preparing, .waiting, .recovering, .suspended, .failed, .paused, .ready]
        return order.compactMap { state in
            guard let count = counts[state] else { return nil }
            let label = state.title.lowercased()
            return count == 1 ? "1 \(label)" : "\(count) \(label)"
        }.joined(separator: " · ")
    }
}

enum WallpaperMemoryPressureLevel: Equatable {
    case normal
    case warning
    case critical
}

enum WallpaperResourcePolicy {
    static func shouldSuspendVideo(pressure: WallpaperMemoryPressureLevel,
                                   playbackRequested: Bool,
                                   alreadySuspended: Bool) -> Bool {
        if pressure == .critical { return true }
        if pressure == .warning && !playbackRequested { return true }
        return alreadySuspended && !playbackRequested
    }
}

enum WallpaperPlaybackSessionKey: Hashable {
    case shared(wallpaperID: UUID)
    case display(displayID: String, wallpaperID: UUID)

    static func make(wallpaperID: UUID, displayID: String, mode: DisplayAssignmentMode) -> Self {
        mode == .sameOnAll ? .shared(wallpaperID: wallpaperID) : .display(displayID: displayID, wallpaperID: wallpaperID)
    }
}

@MainActor
final class DesktopEngine: ObservableObject {
    @Published private(set) var displayPlaybackStates: [String: WallpaperPlaybackState] = [:]
    @Published private(set) var displayErrors: [String: String] = [:]
    @Published private(set) var errorMessage: String?

    let topology = DisplayTopologyManager()

    private final class PlaybackSession {
        let key: WallpaperPlaybackSessionKey
        let player: AVQueuePlayer
        let looper: AVPlayerLooper

        init(key: WallpaperPlaybackSessionKey, url: URL) {
            self.key = key
            let player = AVQueuePlayer()
            player.isMuted = true
            player.actionAtItemEnd = .none
            player.automaticallyWaitsToMinimizeStalling = true
            player.preventsDisplaySleepDuringVideoPlayback = false
            self.player = player
            let template = AVPlayerItem(url: url)
            looper = AVPlayerLooper(player: player, templateItem: template)
        }

        func stop() {
            looper.disableLooping()
            player.pause()
            player.removeAllItems()
        }
    }

    private final class Output {
        let id = UUID()
        let wallpaperID: UUID
        let window: NSWindow
        let view: WallpaperSurfaceView
        let session: PlaybackSession
        var player: AVQueuePlayer { session.player }
        var looper: AVPlayerLooper { session.looper }
        var looperStatus: NSKeyValueObservation?
        var timeControlStatus: NSKeyValueObservation?
        var itemStatusObservations: [NSKeyValueObservation] = []
        var firstFrameObservation: NSKeyValueObservation?
        var failureObserver: NSObjectProtocol?
        var isReady = false
        var hasPresentedFrame = false

        init(wallpaperID: UUID, window: NSWindow, view: WallpaperSurfaceView, session: PlaybackSession) {
            self.wallpaperID = wallpaperID
            self.window = window
            self.view = view
            self.session = session
        }
    }

    private var outputs: [String: Output] = [:]
    private var pendingOutputs: [String: Output] = [:]
    private var playbackSessions: [WallpaperPlaybackSessionKey: PlaybackSession] = [:]
    private var workspaceObservers: [NSObjectProtocol] = []
    private var topologyCancellable: AnyCancellable?
    private var memoryPressureSource: (any DispatchSourceMemoryPressure)?
    private var memoryPressure: WallpaperMemoryPressureLevel = .normal
    private var resourceSuspendedDisplays = Set<String>()
    private var isSystemSuspended = false
    private let logger = Logger(subsystem: "com.studio.desktop", category: "wallpaper-engine")
    private weak var library: Library?

    func restore(using library: Library) {
        guard self.library == nil else { return }
        self.library = library
        topologyCancellable = topology.$displays.dropFirst().sink { [weak self] _ in
            Task { @MainActor in self?.reconcileDisplays() }
        }
        let workspaceCenter = NSWorkspace.shared.notificationCenter
        workspaceObservers = [
            workspaceCenter.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.suspendForSystemSleep() }
            },
            workspaceCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.resumeAfterSystemSleep() }
            },
            workspaceCenter.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.suspendForSystemSleep() }
            },
            workspaceCenter.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.resumeAfterSystemSleep() }
            }
        ]
        installMemoryPressureMonitor()
        reconcileDisplays()
    }

    /// Applies one wallpaper to every connected display. Kept as the product's default action.
    func apply(_ item: Wallpaper, from library: Library, resume: Bool = true) {
        guard validMedia(item, in: library) else { return }
        do {
            try library.assign(item, to: topology.displays)
            try library.setWantsPlayback(resume)
        } catch {
            errorMessage = "Studio couldn’t save this wallpaper assignment."
            logFailure("Apply assignment persistence failed", error: error)
            return
        }
        library.recordUse(item.id)
        for display in topology.displays { resourceSuspendedDisplays.remove(display.id) }
        displayErrors.removeAll()
        errorMessage = nil
        logger.info("Applying wallpaper to all connected displays (kind: \(item.kind, privacy: .public), displays: \(self.topology.displays.count, privacy: .public))")
        reconcileDisplays()
    }

    func apply(_ item: Wallpaper, to display: StudioDisplay, from library: Library, resume: Bool = true) {
        guard validMedia(item, in: library) else { return }
        do {
            try library.assign(item, to: display, connectedDisplays: topology.displays)
            try library.setDisplayPaused(!resume, for: display, connectedDisplays: topology.displays)
        } catch {
            displayErrors[display.id] = "Studio couldn’t save this display’s wallpaper."
            logFailure("Display assignment persistence failed", error: error)
            return
        }
        library.recordUse(item.id)
        resourceSuspendedDisplays.remove(display.id)
        displayErrors[display.id] = nil
        errorMessage = nil
        reconcileDisplays()
    }

    func setAssignmentMode(_ mode: DisplayAssignmentMode) {
        guard let library else { return }
        do { try library.setDisplayMode(mode) }
        catch { errorMessage = "Studio couldn’t save the display mode."; logFailure("Display mode persistence failed", error: error); return }
        reconcileDisplays()
    }

    func setScaling(_ scaling: WallpaperScaling, on display: StudioDisplay) {
        guard let library else { return }
        do { try library.setDisplayScaling(scaling, for: display, connectedDisplays: topology.displays) }
        catch { displayErrors[display.id] = "Studio couldn’t save this display’s scaling."; logFailure("Display scaling persistence failed", error: error); return }
        reconcileDisplays()
    }

    func togglePlayback() {
        if library?.wantsPlayback == true { pause() } else { resume() }
    }

    func togglePlayback(on display: StudioDisplay) {
        if wantsPlayback(on: display) { pause(displayID: display.id) } else { resume(displayID: display.id) }
    }

    func wantsPlayback(on display: StudioDisplay) -> Bool {
        guard let library,
              let assignment = library.assignment(for: display, connectedDisplays: topology.displays),
              library.items.contains(where: { $0.id == assignment.wallpaperID && $0.kind == "Video" }) else { return false }
        return playbackRequested(for: assignment.wallpaperID, on: display, library: library, screens: topology.displays)
    }

    var playbackSummary: String {
        WallpaperPlaybackSummary.resolve(displayPlaybackStates.values)
    }

    func pause() {
        outputs.values.forEach { $0.player.pause() }
        do { try library?.setWantsPlayback(false) }
        catch { logFailure("Could not persist pause intent", error: error) }
        refreshPlaybackState()
    }

    func pause(displayID: String) {
        outputs[displayID]?.player.pause()
        if let display = topology.displays.first(where: { $0.id == displayID }) {
            do { try library?.setDisplayPaused(true, for: display, connectedDisplays: topology.displays) }
            catch { logFailure("Could not persist display pause state", error: error) }
        }
        refreshPlaybackState()
    }

    func resume() {
        guard let library,
              library.items.contains(where: { $0.id == library.activeID && $0.kind == "Video" }) ||
                library.displayAssignments.values.contains(where: { assignment in
                    library.items.contains(where: { $0.id == assignment.wallpaperID && $0.kind == "Video" })
                }) else { return }
        do { try library.setWantsPlayback(true) }
        catch { logFailure("Could not persist playback intent", error: error); return }
        reconcileDisplays()
    }

    func resume(displayID: String) {
        if let display = topology.displays.first(where: { $0.id == displayID }) {
            do { try library?.setDisplayPaused(false, for: display, connectedDisplays: topology.displays) }
            catch { logFailure("Could not persist display resume state", error: error); return }
        }
        guard outputs[displayID] != nil else { reconcileDisplays(); return }
        outputs[displayID]?.player.play()
        refreshPlaybackState()
    }

    func next(on display: StudioDisplay, offset: Int = 1) {
        guard let library,
              let current = library.assignment(for: display).flatMap({ assignment in library.items.first { $0.id == assignment.wallpaperID } }) ?? library.items.first(where: { $0.id == library.activeID }),
              let next = library.step(from: current.id, offset: offset) else { return }
        if library.displayMode == .sameOnAll { apply(next, from: library) }
        else { apply(next, to: display, from: library) }
    }

    func shutdown() {
        stopOutputs()
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        workspaceObservers.removeAll()
        memoryPressureSource?.setEventHandler(handler: nil)
        memoryPressureSource?.cancel()
        memoryPressureSource = nil
        resourceSuspendedDisplays.removeAll()
        topologyCancellable = nil
        topology.shutdown()
    }

    private func validMedia(_ item: Wallpaper, in library: Library) -> Bool {
        guard FileManager.default.fileExists(atPath: library.file(for: item).path) else {
            errorMessage = "The selected wallpaper file is missing."
            logger.error("Apply failed: managed media is missing")
            return false
        }
        return true
    }

    private func reconcileDisplays() {
        guard let library else { stopOutputs(); return }
        let screens = topology.displays
        guard !screens.isEmpty else { stopOutputs(); return }
        let desired = desiredAssignments(for: screens, library: library)
        let connectedIDs = Set(screens.map(\.id))
        resourceSuspendedDisplays.formIntersection(connectedIDs)
        for key in Set(outputs.keys).union(pendingOutputs.keys) where !connectedIDs.contains(key) { removeOutput(key) }

        for display in screens {
            guard let wallpaperID = desired[display.id],
                  let item = library.items.first(where: { $0.id == wallpaperID }),
                  FileManager.default.fileExists(atPath: library.file(for: item).path) else {
                resourceSuspendedDisplays.remove(display.id)
                if desired[display.id] != nil { displayErrors[display.id] = "This display’s wallpaper is unavailable. Choose another wallpaper to retry." }
                if let output = outputs.removeValue(forKey: display.id) { dispose(output) }
                if let output = pendingOutputs.removeValue(forKey: display.id) { dispose(output) }
                continue
            }
            displayErrors[display.id] = nil
            if item.kind == "Video" {
                let playbackRequested = playbackRequested(for: item.id, on: display, library: library, screens: screens)
                if WallpaperResourcePolicy.shouldSuspendVideo(pressure: memoryPressure,
                                                               playbackRequested: playbackRequested,
                                                               alreadySuspended: resourceSuspendedDisplays.contains(display.id)) {
                    resourceSuspendedDisplays.insert(display.id)
                    if let output = outputs.removeValue(forKey: display.id) { dispose(output) }
                    if let output = pendingOutputs.removeValue(forKey: display.id) { dispose(output) }
                    setStaticFallback(item, on: display, library: library)
                    continue
                }
                resourceSuspendedDisplays.remove(display.id)
                let expectedSessionKey = WallpaperPlaybackSessionKey.make(wallpaperID: item.id,
                                                                          displayID: display.id,
                                                                          mode: library.displayMode)
                if outputs[display.id]?.wallpaperID == item.id,
                   outputs[display.id]?.session.key == expectedSessionKey {
                    if let pending = pendingOutputs.removeValue(forKey: display.id) { dispose(pending) }
                    guard let output = outputs[display.id] else { continue }
                    updateSurface(output, for: display)
                    applyPlaybackIntent(to: output, display: display, library: library, screens: screens)
                } else {
                    if pendingOutputs[display.id]?.wallpaperID != item.id || pendingOutputs[display.id]?.session.key != expectedSessionKey {
                        if let pending = pendingOutputs.removeValue(forKey: display.id) { dispose(pending) }
                        setStaticFallback(item, on: display, library: library)
                        pendingOutputs[display.id] = makeOutput(display: display, item: item, url: library.file(for: item))
                    }
                    if let old = outputs[display.id] { updateSurface(old, for: display) }
                }
            } else {
                resourceSuspendedDisplays.remove(display.id)
                if let output = outputs.removeValue(forKey: display.id) { dispose(output) }
                if let output = pendingOutputs.removeValue(forKey: display.id) { dispose(output) }
                setStaticFallback(item, on: display, library: library)
            }
        }
        refreshPlaybackState()
    }

    private func desiredAssignments(for displays: [StudioDisplay], library: Library) -> [String: UUID] {
        if library.displayMode == .sameOnAll, let id = library.activeID {
            let allMatch = displays.allSatisfy { library.assignment(for: $0)?.wallpaperID == id }
            if !allMatch, let item = library.items.first(where: { $0.id == id }) {
                do { try library.assign(item, to: displays) }
                catch { logFailure("Could not persist same-wallpaper display assignments", error: error) }
            }
            return Dictionary(uniqueKeysWithValues: displays.map { ($0.id, id) })
        }

        var result: [String: UUID] = [:]
        for display in displays {
            if let assignment = library.assignment(for: display, connectedDisplays: displays) {
                // Exact or unique fingerprint matches restore prior monitor assignments.
                result[display.id] = assignment.wallpaperID
                continue
            }
            let policy = NewDisplayPolicy(rawValue: UserDefaults.standard.string(forKey: "studio.newDisplayPolicy") ?? "usePrimary") ?? .usePrimary
            let fallbackID: UUID?
            switch policy {
            case .usePrimary:
                let primary = displays.first(where: \.isPrimary)
                fallbackID = primary.flatMap { library.assignment(for: $0, connectedDisplays: displays)?.wallpaperID } ?? library.activeID
            case .useCurrentWallpaper:
                fallbackID = library.activeID
            case .ask:
                fallbackID = nil
                displayErrors[display.id] = "Choose a wallpaper for this newly connected display."
            case .leaveUnchanged:
                fallbackID = nil
            }
            guard let fallbackID, let item = library.items.first(where: { $0.id == fallbackID }) else { continue }
            result[display.id] = fallbackID
            do { try library.assign(item, to: display, connectedDisplays: displays) }
            catch { displayErrors[display.id] = "The fallback assignment couldn’t be saved."; logFailure("New display fallback persistence failed", error: error) }
        }
        return result
    }

    private func screen(for id: String) -> NSScreen? { topology.screen(for: id) }

    private func updateSurface(_ output: Output, for display: StudioDisplay) {
        let frame = screen(for: display.id)?.frame ?? NSRect(x: display.frameX, y: display.frameY, width: display.frameWidth, height: display.frameHeight)
        output.window.setFrame(frame, display: true)
        output.view.frame = NSRect(origin: .zero, size: frame.size)
        output.window.orderFrontRegardless()
    }

    private func applyPlaybackIntent(to output: Output, display: StudioDisplay, library: Library, screens: [StudioDisplay]) {
        guard !isSystemSuspended else { output.player.pause(); return }
        let shouldPlay = playbackRequested(for: output.wallpaperID, on: display, library: library, screens: screens)
        if shouldPlay { output.player.play() } else { output.player.pause() }
    }

    private func playbackRequested(for wallpaperID: UUID, on display: StudioDisplay,
                                   library: Library, screens: [StudioDisplay]) -> Bool {
        guard library.items.contains(where: { $0.id == wallpaperID && $0.kind == "Video" }) else { return false }
        if library.displayMode == .sameOnAll { return library.wantsPlayback }
        let assignment = library.assignment(for: display, connectedDisplays: screens)
        return (library.wantsPlayback && !(assignment?.isPaused ?? false)) ||
            (!library.wantsPlayback && (assignment?.resumeWhileGloballyPaused ?? false))
    }

    private func videoGravity(for scaling: WallpaperScaling) -> AVLayerVideoGravity {
        switch scaling {
        case .fill: .resizeAspectFill
        case .fit: .resizeAspect
        case .stretch: .resize
        }
    }

    private func makeOutput(display: StudioDisplay, item: Wallpaper, url: URL) -> Output {
        let screen = screen(for: display.id)
        let frame = screen?.frame ?? NSRect(x: display.frameX, y: display.frameY, width: display.frameWidth, height: display.frameHeight)
        let sessionKey = WallpaperPlaybackSessionKey.make(wallpaperID: item.id,
                                                          displayID: display.id,
                                                          mode: library?.displayMode ?? .sameOnAll)
        let session: PlaybackSession
        if let existing = playbackSessions[sessionKey] {
            session = existing
        } else {
            session = PlaybackSession(key: sessionKey, url: url)
            playbackSessions[sessionKey] = session
        }
        let view = WallpaperSurfaceView(frame: NSRect(origin: .zero, size: frame.size))
        view.playerLayer.player = session.player
        view.playerLayer.videoGravity = videoGravity(for: library?.assignment(for: display, connectedDisplays: topology.displays)?.scaling ?? .fill)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false, screen: screen)
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) - 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        window.ignoresMouseEvents = true
        window.isOpaque = true
        window.backgroundColor = .black
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderOut(nil)

        let output = Output(wallpaperID: item.id, window: window, view: view, session: session)
        let outputID = output.id
        let displayID = display.id
        // The player can be ready before this specific item is. The looper's status
        // reports whether its replica queue is ready to loop this media.
        output.looperStatus = output.looper.observe(\.status, options: [.initial, .new]) { [weak self] currentLooper, _ in
            let status = currentLooper.status
            guard status == .failed || status == .ready else { return }
            let failure = currentLooper.error as NSError?
            Task { @MainActor in
                guard let self else { return }
                if status == .failed {
                    self.handleFailure(failure, displayID: displayID, wallpaperID: item.id, outputID: outputID)
                } else {
                    self.installReadyOutput(displayID: displayID, wallpaperID: item.id, display: display, outputID: outputID)
                }
            }
        }
        output.timeControlStatus = output.player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] currentPlayer, _ in
            let transport: WallpaperTimeControlState
            switch currentPlayer.timeControlStatus {
            case .playing: transport = .playing
            case .waitingToPlayAtSpecifiedRate: transport = .waiting
            default: transport = .paused
            }
            Task { @MainActor in self?.timeControlChanged(transport, displayID: displayID, outputID: outputID) }
        }
        output.itemStatusObservations = output.looper.loopingPlayerItems.map { playerItem in
            playerItem.observe(\.status, options: [.initial, .new]) { [weak self] observedItem, _ in
                guard observedItem.status == .failed, let failure = observedItem.error else { return }
                Task { @MainActor in
                    self?.handleItemFailure(failure, failedItem: observedItem, displayID: displayID,
                                            wallpaperID: item.id, outputID: outputID)
                }
            }
        }
        output.firstFrameObservation = output.view.playerLayer.observe(\.isReadyForDisplay, options: [.initial, .new]) { [weak self] layer, _ in
            let hasPresentedFrame = layer.isReadyForDisplay
            Task { @MainActor in
                guard let self else { return }
                let currentOutput = self.outputs[displayID].flatMap { $0.id == outputID ? $0 : nil }
                    ?? self.pendingOutputs[displayID].flatMap { $0.id == outputID ? $0 : nil }
                guard let currentOutput else { return }
                currentOutput.hasPresentedFrame = hasPresentedFrame
                self.refreshPlaybackState()
            }
        }
        output.failureObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemFailedToPlayToEndTime,
            object: nil,
            queue: .main
        ) { [weak self] note in
            guard let failedItem = note.object as? AVPlayerItem,
                  let failure = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? NSError else { return }
            Task { @MainActor in
                self?.handleItemFailure(failure, failedItem: failedItem, displayID: displayID, wallpaperID: item.id, outputID: outputID)
            }
        }
        logger.info("Created wallpaper output for display \(display.id, privacy: .public)")
        return output
    }

    private func setStaticFallback(_ item: Wallpaper, on display: StudioDisplay, library: Library) {
        let still = item.kind == "Still" ? library.file(for: item) : library.poster(for: item)
        guard let still, FileManager.default.fileExists(atPath: still.path), let screen = screen(for: display.id) else { return }
        do {
            try NSWorkspace.shared.setDesktopImageURL(still, for: screen, options: [
                .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue,
                .allowClipping: true
            ])
        } catch {
            displayErrors[display.id] = "The static fallback couldn’t be set for this display."
            logFailure("Could not set still fallback for display", error: error)
        }
    }

    private func installReadyOutput(displayID: String, wallpaperID: UUID, display: StudioDisplay, outputID: UUID) {
        guard let output = pendingOutputs[displayID], output.wallpaperID == wallpaperID, output.id == outputID else { return }
        guard pendingOutputs[display.id] === output,
              let library,
              let assignment = library.assignment(for: display, connectedDisplays: topology.displays),
              assignment.wallpaperID == output.wallpaperID,
              let screen = screen(for: display.id) else {
            if pendingOutputs[display.id] === output { pendingOutputs[display.id] = nil }
            dispose(output)
            return
        }
        pendingOutputs[display.id] = nil
        output.isReady = true
        output.window.setFrame(screen.frame, display: true)
        output.view.frame = NSRect(origin: .zero, size: screen.frame.size)
        output.window.orderFrontRegardless()
        let old = outputs.updateValue(output, forKey: display.id)
        old.map(dispose)
        applyPlaybackIntent(to: output, display: display, library: library, screens: topology.displays)
        displayErrors[display.id] = nil
        refreshPlaybackState()
    }

    private func handleFailure(_ error: Error?, displayID: String, wallpaperID: UUID, outputID: UUID) {
        guard let output = pendingOutputs[displayID].flatMap({ $0.wallpaperID == wallpaperID ? $0 : nil })
                ?? outputs[displayID].flatMap({ $0.wallpaperID == wallpaperID ? $0 : nil }),
              output.id == outputID else { return }
        if pendingOutputs[displayID] === output {
            pendingOutputs[displayID] = nil
            dispose(output)
            displayErrors[displayID] = "The new video couldn’t start. The previous wallpaper is still active."
            if outputs[displayID] == nil,
               let library,
               let item = library.items.first(where: { $0.id == output.wallpaperID }),
               let display = topology.displays.first(where: { $0.id == displayID }) {
                setStaticFallback(item, on: display, library: library)
            }
            refreshPlaybackState()
            return
        }
        guard outputs[displayID] === output else { dispose(output); return }
        let failure = error as NSError?
        logger.error("Playback failed for display \(displayID, privacy: .public) (\(failure?.domain ?? "unknown", privacy: .public), \(failure?.code ?? 0, privacy: .public))")
        displayErrors[displayID] = "Video playback failed on this display. The last static wallpaper remains in place."
        if let library,
           let display = topology.displays.first(where: { $0.id == displayID }),
                  let assignment = library.assignment(for: display, connectedDisplays: topology.displays),
           let item = library.items.first(where: { $0.id == assignment.wallpaperID }) {
            setStaticFallback(item, on: display, library: library)
        }
        outputs[displayID] = nil
        dispose(output)
        errorMessage = "Video playback failed on one display; other displays continue."
        refreshPlaybackState()
    }

    private func refreshPlaybackState() {
        guard let library else {
            displayPlaybackStates = [:]
            return
        }
        var states: [String: WallpaperPlaybackState] = [:]
        for display in topology.displays {
            let wallpaperID = library.displayMode == .sameOnAll
                ? library.activeID
                : library.assignment(for: display, connectedDisplays: topology.displays)?.wallpaperID
            guard let wallpaperID,
                  let item = library.items.first(where: { $0.id == wallpaperID }) else {
                states[display.id] = .unassigned
                continue
            }
            if isSystemSuspended {
                states[display.id] = .suspended
            } else if resourceSuspendedDisplays.contains(display.id) {
                states[display.id] = .suspended
            } else if let output = pendingOutputs[display.id], output.wallpaperID == wallpaperID {
                states[display.id] = playbackState(for: output)
            } else if let output = outputs[display.id], output.wallpaperID == wallpaperID {
                states[display.id] = playbackState(for: output)
            } else if displayErrors[display.id] != nil {
                states[display.id] = .failed
            } else if item.kind != "Video" {
                states[display.id] = .ready
            } else {
                states[display.id] = .preparing
            }
        }
        // AVPlayer can report several readiness/transport notifications while
        // settling on a looping item. Avoid invalidating the entire SwiftUI shell
        // when the user-visible state has not actually changed.
        guard states != displayPlaybackStates else { return }
        displayPlaybackStates = states
    }

    private func playbackState(for output: Output) -> WallpaperPlaybackState {
        let transport: WallpaperTimeControlState
        switch output.player.timeControlStatus {
        case .playing: transport = .playing
        case .waitingToPlayAtSpecifiedRate: transport = .waiting
        default: transport = .paused
        }
        return WallpaperPlaybackStateReducer.resolve(isReady: output.isReady,
                                                    hasPresentedFrame: output.hasPresentedFrame,
                                                    timeControl: transport)
    }

    private func timeControlChanged(_: WallpaperTimeControlState, displayID: String, outputID: UUID) {
        let output = outputs[displayID].flatMap { $0.id == outputID ? $0 : nil }
            ?? pendingOutputs[displayID].flatMap { $0.id == outputID ? $0 : nil }
        guard output?.isReady == true else { return }
        // Reading the current player state in the reducer callback avoids publishing
        // stale KVO values if several transport changes arrive before the main actor.
        refreshPlaybackState()
    }

    private func handleItemFailure(_ error: Error, failedItem: AVPlayerItem, displayID: String, wallpaperID: UUID, outputID: UUID) {
        guard let output = outputs[displayID].flatMap({ $0.id == outputID ? $0 : nil })
                ?? pendingOutputs[displayID].flatMap({ $0.id == outputID ? $0 : nil }),
              output.player.currentItem === failedItem || output.looper.loopingPlayerItems.contains(where: { $0 === failedItem }) else { return }
        handleFailure(error, displayID: displayID, wallpaperID: wallpaperID, outputID: outputID)
    }

    private func suspendForSystemSleep() {
        guard !isSystemSuspended else { return }
        isSystemSuspended = true
        outputs.values.forEach { $0.player.pause() }
        refreshPlaybackState()
    }

    private func resumeAfterSystemSleep() {
        guard isSystemSuspended else { return }
        isSystemSuspended = false
        reconcileDisplays()
    }

    private func installMemoryPressureMonitor() {
        guard memoryPressureSource == nil else { return }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: .all, queue: .main)
        source.setEventHandler { [weak self, weak source] in
            guard let source else { return }
            let flags = source.data
            Task { @MainActor [weak self] in self?.handleMemoryPressure(flags) }
        }
        memoryPressureSource = source
        source.activate()
    }

    private func handleMemoryPressure(_ flags: DispatchSource.MemoryPressureEvent) {
        guard memoryPressureSource != nil else { return }
        let next: WallpaperMemoryPressureLevel
        if flags.contains(.critical) { next = .critical }
        else if flags.contains(.warning) { next = .warning }
        else { next = .normal }
        guard memoryPressure != next else { return }
        memoryPressure = next
        logger.info("System memory pressure changed (level: \(String(describing: next), privacy: .public))")
        reconcileDisplays()
    }

    private func logFailure(_ message: String, error: Error) {
        let failure = error as NSError
        logger.error("\(message, privacy: .public) (\(failure.domain, privacy: .public), \(failure.code, privacy: .public))")
    }

    private func removeOutput(_ key: String) {
        if let output = outputs.removeValue(forKey: key) { dispose(output) }
        if let output = pendingOutputs.removeValue(forKey: key) { dispose(output) }
        refreshPlaybackState()
    }

    private func dispose(_ output: Output) {
        output.looperStatus = nil
        output.timeControlStatus = nil
        output.itemStatusObservations.removeAll()
        output.firstFrameObservation = nil
        if let failureObserver = output.failureObserver { NotificationCenter.default.removeObserver(failureObserver) }
        output.failureObserver = nil
        output.view.playerLayer.player = nil
        output.window.orderOut(nil)
        output.window.close()
        let sessionStillInUse = outputs.values.contains { $0.session === output.session }
            || pendingOutputs.values.contains { $0.session === output.session }
        if !sessionStillInUse {
            playbackSessions[output.session.key] = nil
            output.session.stop()
        }
    }

    private func stopOutputs() {
        for key in Set(outputs.keys).union(pendingOutputs.keys) { removeOutput(key) }
        resourceSuspendedDisplays.removeAll()
        displayPlaybackStates = [:]
    }
}
