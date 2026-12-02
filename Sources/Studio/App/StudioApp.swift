import SwiftUI
import AppKit
import UniformTypeIdentifiers

@main
struct StudioApp: App {
    @Environment(\.openWindow) private var openWindow
    @NSApplicationDelegateAdaptor(StudioDelegate.self) private var appDelegate
    @StateObject private var library = Library()
    @StateObject private var engine = DesktopEngine()
    @StateObject private var desktopWidgets = DesktopWidgetManager()

    var body: some Scene {
        Window("Studio", id: "main") {
            DiscoverView(library: library, engine: engine, desktopWidgets: desktopWidgets)
                .frame(minWidth: 940, minHeight: 640)
                .onAppear {
                    engine.restore(using: library)
                    appDelegate.shutdownHandler = { engine.shutdown(); desktopWidgets.shutdown() }
                }
        }
        .defaultSize(width: 1240, height: 840)

        Window("Desktop Host Lab", id: "desktop-host-lab") {
            DesktopHostLabView()
        }
        .defaultSize(width: 760, height: 520)

        WindowGroup("Studio Desktop Widget", id: "studio-desktop-widget", for: UUID.self) { $widgetID in
            if let widgetID {
                DesktopWidgetWindowView(widgetID: widgetID)
                    .environmentObject(desktopWidgets)
                    .environmentObject(engine)
                    .environmentObject(engine.topology)
                    .environmentObject(library)
            }
        }

        if #available(macOS 15.0, *) {
            Window("Desktop Level Probe", id: "desktop-level-probe") {
                DesktopLevelProbeView()
            }
            .windowLevel(.desktop)
            .defaultSize(width: 340, height: 210)
        }

        MenuBarExtra("Studio", systemImage: "sparkles") {
            VStack(alignment: .leading, spacing: 10) {
                if let current = library.items.first(where: { $0.id == library.activeID }) {
                    HStack(spacing: 11) {
                        if let imageURL = library.poster(for: current) ?? (current.kind == "Still" ? library.file(for: current) : nil),
                           let image = PosterImageCache.menuThumbnail(for: imageURL) {
                            Image(nsImage: image).resizable().scaledToFill()
                                .frame(width: 58, height: 58).clipShape(RoundedRectangle(cornerRadius: 8))
                                .accessibilityHidden(true)
                        } else {
                            RoundedRectangle(cornerRadius: 8).fill(.quaternary)
                                .frame(width: 58, height: 58)
                                .overlay { Image(systemName: "photo").foregroundStyle(.secondary) }
                                .accessibilityHidden(true)
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(current.name).font(.headline).lineLimit(2)
                            Text("\(current.kind == "Video" ? "Live video" : "Still image") · \(engine.playbackSummary)")
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("No active wallpaper").font(.headline)
                        Text(engine.playbackSummary).font(.caption).foregroundStyle(.secondary)
                    }
                }
                HStack {
                    Button { step(-1) } label: { Label("Previous", systemImage: "backward.end.fill") }
                        .help("Previous wallpaper").disabled(library.items.isEmpty)
                    Button { engine.togglePlayback() } label: {
                        Label(library.wantsPlayback ? "Pause" : "Play", systemImage: library.wantsPlayback ? "pause.fill" : "play.fill")
                    }
                        .disabled(library.items.first(where: { $0.id == library.activeID })?.kind != "Video")
                    Button { step(1) } label: { Label("Next", systemImage: "forward.end.fill") }
                        .help("Next wallpaper").disabled(library.items.isEmpty)
                    Button { shuffle() } label: { Label("Shuffle", systemImage: "shuffle") }
                        .help("Apply a random wallpaper").disabled(library.items.count < 2)
                }
                if !library.recentlyUsedWallpapers.isEmpty {
                    Divider()
                    Text("Recently used").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    ForEach(Array(library.recentlyUsedWallpapers.prefix(4))) { item in
                        Button { engine.apply(item, from: library) } label: {
                            HStack(spacing: 8) {
                                if let poster = library.poster(for: item), let image = PosterImageCache.menuThumbnail(for: poster, maxPixelSize: 128) {
                                    Image(nsImage: image).resizable().scaledToFill()
                                        .frame(width: 28, height: 28).clipShape(RoundedRectangle(cornerRadius: 4))
                                        .accessibilityHidden(true)
                                } else {
                                    Image(systemName: item.kind == "Video" ? "play.rectangle" : "photo")
                                        .frame(width: 28, height: 28).foregroundStyle(.secondary)
                                        .accessibilityHidden(true)
                                }
                                Text(item.name).lineLimit(1)
                                Spacer(minLength: 4)
                                Text(item.kind == "Video" ? "VIDEO" : "STILL")
                                    .font(.caption2.weight(.medium)).foregroundStyle(.tertiary)
                            }
                        }.buttonStyle(.plain)
                    }
                }
                if !engine.topology.displays.isEmpty {
                    Menu("Displays") {
                        ForEach(engine.topology.displays) { display in
                            Menu(display.name) {
                                Text(library.items.first(where: { $0.id == library.assignment(for: display, connectedDisplays: engine.topology.displays)?.wallpaperID })?.name ?? "No wallpaper assigned")
                                if library.displayMode == .independent {
                                    Text(engine.displayPlaybackStates[display.id]?.title ?? "No wallpaper")
                                    Button(engine.wantsPlayback(on: display) ? "Pause This Display" : "Play This Display") {
                                        engine.togglePlayback(on: display)
                                    }
                                    Button("Next Wallpaper") { engine.next(on: display) }.disabled(library.items.isEmpty)
                                } else {
                                    Text("Shared wallpaper on all displays").font(.caption)
                                }
                            }
                        }
                        Divider()
                        Button("Manage Displays…") { openStudio() }
                    }
                }
                if let issue = engine.errorMessage { Text(issue).font(.caption).foregroundStyle(.orange) }
                Divider()
                Button("Open Studio") { openStudio() }
                Button("Desktop Host Lab…") { openWindow(id: "desktop-host-lab") }
                Button("Import Wallpapers…") { ImportCoordinator.present(library: library) }
                    .disabled(library.isImporting)
                SettingsLink { Text("Settings…") }
                Divider()
                Button("Quit Studio") { engine.shutdown(); NSApp.terminate(nil) }
            }.padding(12).frame(width: 260)
        }
        .menuBarExtraStyle(.window)

        Settings {
            StudioSettingsView(library: library, engine: engine)
        }
    }

    private func openStudio() {
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { $0.title == "Studio" }) { window.makeKeyAndOrderFront(nil) }
    }

    private func step(_ offset: Int) {
        guard let item = library.step(from: library.activeID, offset: offset) else { return }
        engine.apply(item, from: library)
    }

    private func shuffle() {
        guard let item = library.shuffle(excluding: library.activeID) else { return }
        engine.apply(item, from: library)
    }
}

@MainActor
enum ImportCoordinator {
    static func present(library: Library) {
        guard !library.isImporting else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = Library.supportedImportExtensions.compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.title = "Import Wallpapers"
        panel.prompt = "Import"
        panel.message = "Choose images or videos to add to My Library. Original files stay untouched."
        NSApp.activate(ignoringOtherApps: true)
        panel.begin { response in
            guard response == .OK, !panel.urls.isEmpty else { return }
            library.beginImport(panel.urls)
        }
    }
}

@MainActor
final class StudioDelegate: NSObject, NSApplicationDelegate {
    var shutdownHandler: (() -> Void)?
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) { shutdownHandler?() }
}
