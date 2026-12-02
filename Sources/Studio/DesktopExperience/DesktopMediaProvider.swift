import AppKit
import Combine
import Foundation

enum DesktopMediaSource: String, CaseIterable, Identifiable, Sendable {
    case automatic = "Automatic"
    case appleMusic = "Apple Music"
    case spotify = "Spotify"
    var id: String { rawValue }
}

struct DesktopMediaTrack: Equatable, Sendable {
    var title: String
    var artist: String
    var album: String
    var duration: TimeInterval
    var position: TimeInterval
    var artworkData: Data?
    var source: DesktopMediaSource = .appleMusic
    var artworkURL: URL? = nil
    var spotifyURI: String? = nil

    var identity: String { spotifyURI ?? "\(source.rawValue)\u{1f}\(artist)\u{1f}\(album)\u{1f}\(title)" }
}

enum DesktopMediaTransport: Equatable, Sendable {
    case playPause
    case previous
    case next
    case seek(TimeInterval)
}

enum DesktopMediaProviderFailure: Error, Equatable, Sendable {
    case applicationNotInstalled
    case applicationNotRunning
    case noCurrentTrack
    case permissionDenied
    case unavailable(String)
}

enum DesktopMediaProviderState: Equatable, Sendable {
    case disconnected
    case connecting
    case unavailable(String)
    case permissionDenied
    case stopped(source: DesktopMediaSource)
    case playing(DesktopMediaTrack)
    case paused(DesktopMediaTrack)

    var track: DesktopMediaTrack? {
        switch self {
        case .playing(let track), .paused(let track): track
        default: nil
        }
    }

    var source: DesktopMediaSource? {
        switch self {
        case .playing(let track), .paused(let track): track.source
        case .stopped(let source): source
        default: nil
        }
    }

    var isConnected: Bool {
        switch self {
        case .playing, .paused, .stopped: true
        default: false
        }
    }
}

@MainActor
protocol DesktopMediaProvider: AnyObject, Sendable {
    var source: DesktopMediaSource { get }
    var displayName: String { get }
    func snapshot() async -> DesktopMediaProviderState
    func send(_ transport: DesktopMediaTransport) async -> DesktopMediaProviderState
}

/// Spotify's installed scripting dictionary declares duration in seconds and player
/// position as a writable real, also in seconds. The provider never launches Spotify.
@MainActor
final class SpotifyMediaProvider: DesktopMediaProvider {
    static let bundleIdentifier = "com.spotify.client"
    let source = DesktopMediaSource.spotify
    let displayName = "Spotify"
    private static let artworkCache = SpotifyArtworkCache.shared

    var isInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: Self.bundleIdentifier) != nil
    }

    var isRunning: Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleIdentifier).contains { !$0.isTerminated }
    }

    func snapshot() async -> DesktopMediaProviderState {
        guard isInstalled else { return .unavailable("Spotify is not installed on this Mac.") }
        guard isRunning else { return .unavailable("Spotify is not running. Open Spotify and start playback, then reconnect.") }
        let result = await Task.detached(priority: .utility) { Self.readSnapshot() }.value
        guard var track = result.state.track, let url = track.artworkURL else { return result.state }
        track.artworkData = await Self.artworkCache.data(for: url)
        if case .playing = result.state { return .playing(track) }
        return .paused(track)
    }

    func send(_ transport: DesktopMediaTransport) async -> DesktopMediaProviderState {
        guard isInstalled else { return .unavailable("Spotify is not installed on this Mac.") }
        guard isRunning else { return .unavailable("Spotify is not running. Open Spotify to use its controls.") }
        let script: String
        switch transport {
        case .playPause: script = "tell application id \"com.spotify.client\" to playpause"
        case .previous: script = "tell application id \"com.spotify.client\" to previous track"
        case .next: script = "tell application id \"com.spotify.client\" to next track"
        case .seek(let seconds):
            let safe = max(0, seconds.isFinite ? seconds : 0)
            let position = String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), safe)
            script = "tell application id \"com.spotify.client\" to set player position to \(position)"
        }
        let result = await Task.detached(priority: .userInitiated) { Self.execute(script) }.value
        guard result.succeeded else { return Self.state(for: result.failure, source: .spotify) }
        return await snapshot()
    }

    /// Unit-testable translation of values returned by the installed Spotify dictionary.
    nonisolated static func track(state: String, title: String, artist: String, album: String,
                                  artworkURL: String, spotifyURI: String, durationSeconds: String,
                                  positionSeconds: String) -> DesktopMediaProviderState {
        guard let duration = Double(durationSeconds), let position = Double(positionSeconds),
              duration.isFinite, position.isFinite, duration >= 0 else {
            return .unavailable("Spotify returned invalid duration or playback position values.")
        }
        guard state.lowercased() != "stopped" else { return .stopped(source: .spotify) }
        let url = URL(string: artworkURL)
        let boundedPosition = min(duration, max(0, position))
        let track = DesktopMediaTrack(title: title, artist: artist, album: album,
                                      duration: duration, position: boundedPosition,
                                      source: .spotify, artworkURL: url,
                                      spotifyURI: spotifyURI.isEmpty ? nil : spotifyURI)
        return state.lowercased() == "playing" ? .playing(track) : .paused(track)
    }

    private struct ReadResult: Sendable {
        var state: DesktopMediaProviderState
        var failure: DesktopMediaProviderFailure?
        var succeeded: Bool { failure == nil }
    }

    private struct ScriptResult: Sendable {
        var values: [String]
        var failure: DesktopMediaProviderFailure?
        var succeeded: Bool { failure == nil }
    }

    nonisolated private static func readSnapshot() -> ReadResult {
        let source = """
        tell application id "com.spotify.client"
            if player state is stopped then return {"stopped"}
            set currentItem to current track
            return {player state as text, name of currentItem as text, artist of currentItem as text, album of currentItem as text, artwork url of currentItem as text, spotify url of currentItem as text, duration of currentItem as text, player position as text}
        end tell
        """
        let result = execute(source)
        guard result.succeeded else { return ReadResult(state: state(for: result.failure, source: .spotify), failure: result.failure) }
        guard let state = result.values.first?.lowercased() else { return ReadResult(state: .stopped(source: .spotify), failure: nil) }
        guard state != "stopped" else { return ReadResult(state: .stopped(source: .spotify), failure: nil) }
        guard result.values.count >= 8 else {
            return ReadResult(state: .unavailable("Spotify returned incomplete track information."), failure: nil)
        }
        let mapped = Self.track(state: state, title: result.values[1], artist: result.values[2], album: result.values[3],
                                artworkURL: result.values[4], spotifyURI: result.values[5],
                                durationSeconds: result.values[6], positionSeconds: result.values[7])
        return ReadResult(state: mapped, failure: nil)
    }

    nonisolated private static func execute(_ source: String) -> ScriptResult {
        guard let script = NSAppleScript(source: source) else {
            return ScriptResult(values: [], failure: .unavailable("The Spotify script could not be created."))
        }
        var errorInfo: NSDictionary?
        let descriptor = script.executeAndReturnError(&errorInfo)
        if errorInfo != nil {
            let number = (errorInfo?[NSAppleScript.errorNumber] as? NSNumber)?.intValue
            if number == -1743 || number == -10004 { return ScriptResult(values: [], failure: .permissionDenied) }
            let message = errorInfo?[NSAppleScript.errorMessage] as? String ?? "Spotify could not be reached."
            return ScriptResult(values: [], failure: .unavailable(message))
        }
        if descriptor.descriptorType == typeAEList {
            let values = (1...descriptor.numberOfItems).compactMap { descriptor.atIndex($0)?.stringValue }
            return ScriptResult(values: values, failure: nil)
        }
        return ScriptResult(values: [], failure: nil)
    }

    nonisolated private static func state(for failure: DesktopMediaProviderFailure?, source: DesktopMediaSource) -> DesktopMediaProviderState {
        switch failure {
        case .permissionDenied: .permissionDenied
        case .applicationNotInstalled: .unavailable("Spotify is not installed on this Mac.")
        case .applicationNotRunning: .unavailable("Spotify is not running. Open Spotify and reconnect.")
        case .noCurrentTrack: .stopped(source: source)
        case .unavailable(let message): .unavailable(message)
        case nil: .unavailable("Spotify is unavailable.")
        }
    }
}

private actor SpotifyArtworkCache {
    static let shared = SpotifyArtworkCache()
    private var values: [URL: Data] = [:]
    private var order: [URL] = []
    private var inflight: [URL: Task<Data?, Never>] = [:]
    private var failed = Set<URL>()

    func data(for url: URL) async -> Data? {
        if let data = values[url] { return data }
        if failed.contains(url) { return nil }
        if let task = inflight[url] { return await task.value }
        guard url.scheme == "https", url.host == "i.scdn.co" || url.host?.hasSuffix(".scdn.co") == true else { return nil }
        let task = Task<Data?, Never> {
            var request = URLRequest(url: url)
            request.timeoutInterval = 8
            request.setValue("Studio/1.0 (Now Playing artwork)", forHTTPHeaderField: "User-Agent")
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  data.count <= 12 * 1_024 * 1_024,
                  NSImage(data: data) != nil else { return nil }
            return data
        }
        inflight[url] = task
        let data = await task.value
        inflight.removeValue(forKey: url)
        if let data {
            values[url] = data
            order.removeAll { $0 == url }
            order.append(url)
            if order.count > 8 { values.removeValue(forKey: order.removeFirst()) }
        } else {
            failed.insert(url)
            if failed.count > 32, let first = failed.first { failed.remove(first) }
        }
        return data
    }
}

/// Apple Music is addressed only by its documented bundle ID and scripting interface.
@MainActor
final class AppleMusicMediaProvider: DesktopMediaProvider {
    let source = DesktopMediaSource.appleMusic
    let displayName = "Apple Music"
    private var cachedArtworkIdentity: String?
    private var cachedArtwork: Data?

    func snapshot() async -> DesktopMediaProviderState {
        guard isInstalled else { return .unavailable("Apple Music is not installed on this Mac.") }
        guard isRunning else { return .unavailable("Apple Music is not running. Open it and start playback, then reconnect.") }
        let previousIdentity = cachedArtworkIdentity
        let previousArtwork = cachedArtwork
        let result = await Task.detached(priority: .utility) {
            Self.readSnapshot(previousIdentity: previousIdentity, previousArtwork: previousArtwork)
        }.value
        if let (identity, artwork) = result.artworkUpdate {
            cachedArtworkIdentity = identity
            cachedArtwork = artwork
        }
        return result.state
    }

    func send(_ transport: DesktopMediaTransport) async -> DesktopMediaProviderState {
        guard isInstalled else { return .unavailable("Apple Music is not installed on this Mac.") }
        guard isRunning else { return .unavailable("Apple Music is not running. Open it to use its controls.") }
        let script: String
        switch transport {
        case .playPause: script = "tell application id \"com.apple.Music\" to playpause"
        case .previous: script = "tell application id \"com.apple.Music\" to previous track"
        case .next: script = "tell application id \"com.apple.Music\" to next track"
        case .seek: return .unavailable("Seeking is not exposed by Apple Music’s supported Studio controls.")
        }
        let result = await Task.detached(priority: .userInitiated) { Self.execute(script) }.value
        guard result.succeeded else { return Self.state(for: result.failure) }
        return await snapshot()
    }

    private var isInstalled: Bool { NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Music") != nil }
    private var isRunning: Bool {
        NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Music").contains { !$0.isTerminated }
    }

    private struct ReadResult: Sendable { var state: DesktopMediaProviderState; var artworkUpdate: (String, Data?)? }
    private struct ScriptResult: Sendable { var values: [String]; var rawData: Data?; var failure: DesktopMediaProviderFailure?; var succeeded: Bool { failure == nil } }

    nonisolated private static func readSnapshot(previousIdentity: String?, previousArtwork: Data?) -> ReadResult {
        let source = """
        tell application id "com.apple.Music"
            if player state is stopped then return {"stopped"}
            set currentItem to current track
            return {player state as text, name of currentItem as text, artist of currentItem as text, album of currentItem as text, duration of currentItem as text, player position as text}
        end tell
        """
        let read = execute(source)
        guard read.succeeded else { return ReadResult(state: state(for: read.failure), artworkUpdate: nil) }
        guard let stateText = read.values.first?.lowercased() else { return ReadResult(state: .stopped(source: .appleMusic), artworkUpdate: nil) }
        guard stateText != "stopped" else { return ReadResult(state: .stopped(source: .appleMusic), artworkUpdate: nil) }
        guard read.values.count >= 6 else { return ReadResult(state: .unavailable("Apple Music returned incomplete track information."), artworkUpdate: nil) }
        let title = read.values[1]
        let artist = read.values[2]
        let album = read.values[3]
        let duration = max(0, Double(read.values[4]) ?? 0)
        let position = min(duration, max(0, Double(read.values[5]) ?? 0))
        let identity = "\(artist)\u{1f}\(album)\u{1f}\(title)"
        var artwork = previousIdentity == identity ? previousArtwork : nil
        var update: (String, Data?)?
        if previousIdentity != identity {
            let art = execute("""
            tell application id "com.apple.Music"
                try
                    return raw data of artwork 1 of current track
                on error
                    return missing value
                end try
            end tell
            """)
            if art.succeeded { artwork = art.rawData }
            update = (identity, artwork)
        }
        let track = DesktopMediaTrack(title: title, artist: artist, album: album, duration: duration,
                                      position: position, artworkData: artwork, source: .appleMusic)
        return ReadResult(state: stateText == "playing" ? .playing(track) : .paused(track), artworkUpdate: update)
    }

    nonisolated private static func execute(_ source: String) -> ScriptResult {
        guard let script = NSAppleScript(source: source) else { return ScriptResult(values: [], rawData: nil, failure: .unavailable("The Apple Music script could not be created.")) }
        var errorInfo: NSDictionary?
        let descriptor = script.executeAndReturnError(&errorInfo)
        if errorInfo != nil {
            let number = (errorInfo?[NSAppleScript.errorNumber] as? NSNumber)?.intValue
            if number == -1743 || number == -10004 { return ScriptResult(values: [], rawData: nil, failure: .permissionDenied) }
            let message = errorInfo?[NSAppleScript.errorMessage] as? String ?? "Apple Music could not be reached."
            return ScriptResult(values: [], rawData: nil, failure: .unavailable(message))
        }
        if descriptor.descriptorType == typeAEList {
            let values = (1...descriptor.numberOfItems).compactMap { descriptor.atIndex($0)?.stringValue }
            return ScriptResult(values: values, rawData: nil, failure: nil)
        }
        return ScriptResult(values: [], rawData: descriptor.descriptorType == typeNull ? nil : descriptor.data, failure: nil)
    }

    nonisolated private static func state(for failure: DesktopMediaProviderFailure?) -> DesktopMediaProviderState {
        switch failure {
        case .applicationNotInstalled: .unavailable("Apple Music is not installed on this Mac.")
        case .applicationNotRunning: .unavailable("Apple Music is not running. Open it and reconnect.")
        case .noCurrentTrack: .stopped(source: .appleMusic)
        case .permissionDenied: .permissionDenied
        case .unavailable(let message): .unavailable(message)
        case nil: .unavailable("Apple Music is unavailable.")
        }
    }
}

@MainActor
final class DesktopMediaSampler: ObservableObject {
    @Published private(set) var state: DesktopMediaProviderState = .disconnected
    @Published private(set) var selection: DesktopMediaSource

    private let appleMusic: any DesktopMediaProvider
    private let spotify: any DesktopMediaProvider
    private var visibleClients = Set<UUID>()
    private var refreshTask: Task<Void, Never>?
    private var operationID = UUID()

    init(selection: DesktopMediaSource = .automatic,
         appleMusic: any DesktopMediaProvider = AppleMusicMediaProvider(),
         spotify: any DesktopMediaProvider = SpotifyMediaProvider()) {
        self.selection = selection
        self.appleMusic = appleMusic
        self.spotify = spotify
    }

    convenience init(provider: any DesktopMediaProvider) {
        self.init(selection: provider.source, appleMusic: provider,
                  spotify: provider.source == .spotify ? provider : SpotifyMediaProvider())
    }

    func setSelection(_ selection: DesktopMediaSource) {
        guard self.selection != selection else { return }
        self.selection = selection
        operationID = UUID()
        stopRefreshLoop()
        state = .disconnected
    }

    func acquire(_ id: UUID) {
        visibleClients.insert(id)
        if state.isConnected { startRefreshLoop() }
    }

    func release(_ id: UUID) {
        visibleClients.remove(id)
        if visibleClients.isEmpty { stopRefreshLoop() }
    }

    /// Contacts providers only after an explicit Connect action. Automatic mode reads
    /// both without launching either app. Spotify wins ties; Apple Music is fallback.
    func connect() {
        guard state != .connecting else { return }
        let operation = UUID()
        operationID = operation
        state = .connecting
        Task { [weak self] in
            guard let self else { return }
            let result = await self.snapshotForSelection()
            guard self.operationID == operation else { return }
            self.state = result
            if result.isConnected { self.startRefreshLoop() }
        }
    }

    func refresh() { connect() }

    func perform(_ transport: DesktopMediaTransport) {
        guard state.isConnected else { return }
        let operation = UUID()
        operationID = operation
        Task { [weak self] in
            guard let self else { return }
            let provider = self.commandProvider()
            let result = await provider.send(transport)
            guard self.operationID == operation else { return }
            self.state = result
            if result.isConnected { self.startRefreshLoop() }
        }
    }

    func stop() {
        operationID = UUID()
        stopRefreshLoop()
        visibleClients.removeAll()
        state = .disconnected
    }

    private func commandProvider() -> any DesktopMediaProvider {
        switch selection {
        case .spotify: spotify
        case .appleMusic: appleMusic
        case .automatic: state.source == .spotify ? spotify : appleMusic
        }
    }

    private func snapshotForSelection() async -> DesktopMediaProviderState {
        switch selection {
        case .appleMusic: return await appleMusic.snapshot()
        case .spotify: return await spotify.snapshot()
        case .automatic:
            async let apple = appleMusic.snapshot()
            async let spot = spotify.snapshot()
            let (appleState, spotifyState) = await (apple, spot)
            if case .playing = spotifyState { return spotifyState }
            if case .playing = appleState { return appleState }
            if case .paused = spotifyState { return spotifyState }
            if case .paused = appleState { return appleState }
            if case .stopped = spotifyState { return spotifyState }
            if case .stopped = appleState { return appleState }
            if case .permissionDenied = spotifyState { return spotifyState }
            if case .permissionDenied = appleState { return appleState }
            if case .unavailable(let message) = spotifyState,
               !message.contains("not running"), !message.contains("not installed") { return spotifyState }
            return appleState
        }
    }

    private func startRefreshLoop() {
        guard refreshTask == nil, !visibleClients.isEmpty else { return }
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(2)) } catch { break }
                guard let self, !self.visibleClients.isEmpty else { break }
                let result = await self.snapshotForSelection()
                guard !Task.isCancelled else { break }
                self.state = result
                if !result.isConnected { break }
            }
            self?.refreshTask = nil
        }
    }

    private func stopRefreshLoop() {
        refreshTask?.cancel()
        refreshTask = nil
    }
}
