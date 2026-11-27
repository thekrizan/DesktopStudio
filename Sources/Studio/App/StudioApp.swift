import SwiftUI
import AppKit

@main
struct StudioApp: App {
    @NSApplicationDelegateAdaptor(StudioDelegate.self) private var appDelegate
    @StateObject private var library = Library()
    @StateObject private var engine = DesktopEngine()

    var body: some Scene {
        Window("Studio", id: "main") {
            DiscoverView(library: library, engine: engine)
                .frame(minWidth: 940, minHeight: 640)
                .onAppear {
                    engine.restore(using: library)
                    appDelegate.shutdownHandler = { engine.shutdown() }
                }
        }
        .defaultSize(width: 1240, height: 840)

        MenuBarExtra("Studio", systemImage: "sparkles") {
            VStack(alignment: .leading, spacing: 10) {
                Text(library.items.first(where: { $0.id == library.activeID })?.name ?? "No active wallpaper")
                    .font(.headline).lineLimit(1)
                Text(engine.isPlaying ? "Playing" : (library.activeID == nil ? "Choose a wallpaper" : "Paused"))
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Button("Previous") { step(-1) }.disabled(library.items.isEmpty)
                    Button(engine.isPlaying ? "Pause" : "Play") { engine.togglePlayback() }
                        .disabled(library.items.first(where: { $0.id == library.activeID })?.kind != "Video")
                    Button("Next") { step(1) }.disabled(library.items.isEmpty)
                    Button("Shuffle") { shuffle() }.disabled(library.items.count < 2)
                }
                if let issue = engine.errorMessage { Text(issue).font(.caption).foregroundStyle(.orange) }
                Divider()
                Button("Open Studio") { openStudio() }
                Button("Import Wallpaper…") { ImportCoordinator.present(library: library) }
                SettingsLink { Text("Settings…") }
                Divider()
                Button("Quit Studio") { engine.shutdown(); NSApp.terminate(nil) }
            }.padding(12).frame(width: 260)
        }
        .menuBarExtraStyle(.window)

        Settings {
            StudioSettingsView(library: library)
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
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .movie]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        Task {
            for url in panel.urls {
                do { try await library.importFile(url) }
                catch { library.importError = error.localizedDescription }
            }
        }
    }
}

@MainActor
final class StudioDelegate: NSObject, NSApplicationDelegate {
    var shutdownHandler: (() -> Void)?
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationWillTerminate(_ notification: Notification) { shutdownHandler?() }
}
