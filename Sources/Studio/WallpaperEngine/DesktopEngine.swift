import AppKit
import AVFoundation
import CoreGraphics
import Combine
import OSLog

struct DisplayIdentity: Hashable, Sendable {
    let uuid: String

    @MainActor
    init?(screen: NSScreen) {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber,
              let rawUUID = CGDisplayCreateUUIDFromDisplayID(CGDirectDisplayID(number.uint32Value))?.takeRetainedValue() else { return nil }
        uuid = CFUUIDCreateString(kCFAllocatorDefault, rawUUID) as String
    }
}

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

@MainActor
final class DesktopEngine: ObservableObject {
    @Published private(set) var isPlaying = false
    @Published private(set) var errorMessage: String?

    private struct Output {
        let window: NSWindow
        let view: WallpaperSurfaceView
        let player: AVQueuePlayer
        let looper: AVPlayerLooper
        var itemStatus: NSKeyValueObservation?
        var failureObserver: NSObjectProtocol?
    }

    private var outputs: [String: Output] = [:]
    private var active: (item: Wallpaper, url: URL)?
    private var screenObserver: NSObjectProtocol?
    private let logger = Logger(subsystem: "com.studio.desktop", category: "wallpaper-engine")
    private weak var library: Library?

    func restore(using library: Library) {
        guard self.library == nil else { return }
        self.library = library
        screenObserver = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.reconcileDisplays() }
        }
        guard let id = library.activeID, let item = library.items.first(where: { $0.id == id }) else { return }
        apply(item, from: library, resume: library.wantsPlayback)
    }

    func apply(_ item: Wallpaper, from library: Library, resume: Bool = true) {
        guard FileManager.default.fileExists(atPath: library.file(for: item).path) else {
            errorMessage = "The selected wallpaper file is missing."
            logger.error("Apply failed: managed media is missing")
            return
        }
        do { try library.setActive(item.id) }
        catch {
            errorMessage = "Studio couldn’t save this wallpaper selection."
            logFailure("Apply selection persistence failed", error: error)
            return
        }
        if resume {
            do { try library.setWantsPlayback(true) }
            catch { logFailure("Could not persist playback intent", error: error) }
        }
        active = (item, library.file(for: item))
        errorMessage = nil
        logger.info("Applying wallpaper \(item.id.uuidString, privacy: .public) (\(item.kind, privacy: .public))")
        stopOutputs()
        setStaticFallback(for: item, library: library)
        if item.kind == "Video" { reconcileDisplays() }
        else { isPlaying = false }
    }

    func togglePlayback() {
        if isPlaying { pause() } else { resume() }
    }

    func pause() {
        outputs.values.forEach { $0.player.pause() }
        isPlaying = false
        do { try library?.setWantsPlayback(false) }
        catch { logFailure("Could not persist pause intent", error: error) }
    }

    func resume() {
        guard active?.item.kind == "Video" else { return }
        do { try library?.setWantsPlayback(true) }
        catch {
            logFailure("Could not persist playback intent", error: error)
            return
        }
        if outputs.isEmpty { reconcileDisplays(); return }
        outputs.values.forEach { $0.player.play() }
        isPlaying = true
    }

    func shutdown() {
        stopOutputs()
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
    }

    private func reconcileDisplays() {
        guard let active, active.item.kind == "Video" else { stopOutputs(); return }
        let screens = targetScreens.compactMap { screen -> (String, NSScreen)? in
            guard let identity = DisplayIdentity(screen: screen) else { return nil }
            return (identity.uuid, screen)
        }
        let liveIDs = Set(screens.map(\.0))
        for key in outputs.keys where !liveIDs.contains(key) { removeOutput(key) }
        for (key, screen) in screens where outputs[key] == nil {
            outputs[key] = makeOutput(screen: screen, key: key, url: active.url)
        }
        for (key, screen) in screens {
            guard let output = outputs[key] else { continue }
            output.window.setFrame(screen.frame, display: true)
            output.view.frame = NSRect(origin: .zero, size: screen.frame.size)
            output.window.orderFrontRegardless()
        }
        if library?.wantsPlayback == true {
            outputs.values.forEach { $0.player.play() }
            isPlaying = !outputs.isEmpty
        } else {
            outputs.values.forEach { $0.player.pause() }
            isPlaying = false
        }
    }

    private var targetScreens: [NSScreen] {
        if let primary = NSScreen.main { return [primary] }
        return Array(NSScreen.screens.prefix(1))
    }

    private func makeOutput(screen: NSScreen, key: String, url: URL) -> Output {
        let player = AVQueuePlayer()
        player.isMuted = true
        player.actionAtItemEnd = .none
        player.automaticallyWaitsToMinimizeStalling = true
        player.preventsDisplaySleepDuringVideoPlayback = false

        let template = AVPlayerItem(url: url)
        let looper = AVPlayerLooper(player: player, templateItem: template)
        let view = WallpaperSurfaceView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.playerLayer.player = player
        let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false, screen: screen)
        window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) - 1)
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        window.ignoresMouseEvents = true
        window.isOpaque = true
        window.backgroundColor = .black
        window.hasShadow = false
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFrontRegardless()

        var output = Output(window: window, view: view, player: player, looper: looper)
        output.itemStatus = template.observe(\.status, options: [.initial, .new]) { [weak self] item, _ in
            guard item.status == .failed else { return }
            Task { @MainActor in self?.handleFailure(item.error, displayID: key) }
        }
        output.failureObserver = NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: template, queue: .main) { [weak self] note in
            let failure = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
            Task { @MainActor in self?.handleFailure(failure, displayID: key) }
        }
        logger.info("Created wallpaper output for display \(key, privacy: .public)")
        return output
    }

    private func setStaticFallback(for item: Wallpaper, library: Library) {
        let still = item.kind == "Still" ? library.file(for: item) : library.poster(for: item)
        guard let still, FileManager.default.fileExists(atPath: still.path) else { return }
        for screen in targetScreens {
            do {
                try NSWorkspace.shared.setDesktopImageURL(still, for: screen, options: [
                    .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue,
                    .allowClipping: true
                ])
            } catch {
                logFailure("Could not set still fallback for display", error: error)
            }
        }
    }

    private func handleFailure(_ error: Error?, displayID: String) {
        let failure = error as NSError?
        logger.error("Playback failed for display \(displayID, privacy: .public) (\(failure?.domain ?? "unknown", privacy: .public), \(failure?.code ?? 0, privacy: .public))")
        errorMessage = "Video playback failed. The still wallpaper remains in place."
        removeOutput(displayID)
        isPlaying = outputs.values.contains { $0.player.rate != 0 }
    }

    private func logFailure(_ message: String, error: Error) {
        let failure = error as NSError
        logger.error("\(message, privacy: .public) (\(failure.domain, privacy: .public), \(failure.code, privacy: .public))")
    }

    private func removeOutput(_ key: String) {
        guard var output = outputs.removeValue(forKey: key) else { return }
        output.itemStatus = nil
        if let observer = output.failureObserver { NotificationCenter.default.removeObserver(observer) }
        output.looper.disableLooping()
        output.player.pause()
        output.player.removeAllItems()
        output.view.playerLayer.player = nil
        output.window.orderOut(nil)
        output.window.close()
    }

    private func stopOutputs() {
        for key in Array(outputs.keys) { removeOutput(key) }
        isPlaying = false
    }
}
