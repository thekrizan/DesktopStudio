import SwiftUI

struct StudioSettingsView: View {
    @ObservedObject var library: Library
    @ObservedObject var engine: DesktopEngine
    @AppStorage("studio.appearance") private var appearance = "System"
    @AppStorage("studio.accent") private var accent = "Sage"
    @State private var countdownEnabled = WidgetSharedData.countdownDate != nil
    @State private var countdownTarget = WidgetSharedData.countdownDate ?? Calendar.current.date(byAdding: .day, value: 30, to: .now) ?? .now

    var body: some View {
        TabView {
            generalPage.tabItem { Label("General", systemImage: "gearshape") }
            appearancePage.tabItem { Label("Appearance", systemImage: "circle.lefthalf.filled") }
            playbackPage.tabItem { Label("Playback", systemImage: "play.rectangle") }
            displaysPage.tabItem { Label("Displays", systemImage: "display.2") }
            libraryPage.tabItem { Label("Library", systemImage: "square.grid.2x2") }
            sourcesPage.tabItem { Label("Sources", systemImage: "globe") }
            widgetsPage.tabItem { Label("Widgets", systemImage: "widget.small") }
            privacyPage.tabItem { Label("Privacy", systemImage: "hand.raised") }
            aboutPage.tabItem { Label("About", systemImage: "info.circle") }
        }
        .frame(width: 650, height: 430)
        .tint(accent == "Copper" ? Color(red: 0.71, green: 0.54, blue: 0.40) : Color(red: 0.63, green: 0.67, blue: 0.55))
    }

    private var generalPage: some View {
        Form {
            Section("Studio") {
                LabeledContent("Menu bar") { Text("Studio stays available when its window is closed.").foregroundStyle(.secondary) }
                LabeledContent("Startup restoration") { Text("The last selected wallpaper is restored when Studio opens.").foregroundStyle(.secondary) }
                LabeledContent("Launch at login") { Text("Not yet available").foregroundStyle(.tertiary) }
            }
        }.padding(24)
    }

    private var appearancePage: some View {
        Form {
            Section("Appearance") {
                Picker("Appearance", selection: $appearance) {
                    Text("System").tag("System")
                    Text("Light").tag("Light")
                    Text("Dark").tag("Dark")
                }
                Picker("Accent colour", selection: $accent) {
                    Text("Sage").tag("Sage")
                    Text("Copper").tag("Copper")
                }
                LabeledContent("Motion and transparency") { Text("Follows macOS Accessibility settings").foregroundStyle(.secondary) }
            }
        }.padding(24)
    }

    private var playbackPage: some View {
        Form {
            Section("Current engine") {
                LabeledContent("Playback") { Text("AVFoundation · muted by default") }
                LabeledContent("Looping") { Text("Continuous video loop") }
                LabeledContent("Display support") { Text("Independent outputs for connected displays") }
            }
            Section("Coming later") {
                Text("Battery-aware quality policies and scene frame-rate controls are not implemented yet. Per-display assignments are available in the Displays section; physical multi-monitor behavior still needs validation.").foregroundStyle(.secondary)
            }
        }.padding(24)
    }

    private var displaysPage: some View {
        Form {
            Section("Connected displays") {
                if engine.topology.displays.isEmpty {
                    Text("No connected displays detected.").foregroundStyle(.secondary)
                }
                ForEach(engine.topology.displays) { display in
                    LabeledContent(display.name) {
                        VStack(alignment: .trailing, spacing: 3) {
                            Text("\(display.isBuiltIn ? "Built-in" : "External") · \(display.resolutionLabel)")
                            if let id = library.assignment(for: display, connectedDisplays: engine.topology.displays)?.wallpaperID,
                               let wallpaper = library.items.first(where: { $0.id == id }) {
                                Text(wallpaper.name).foregroundStyle(.secondary)
                            }
                        }.font(.caption)
                    }
                }
            }
            Section("Assignments") {
                Picker(
                    "Wallpaper mode",
                    selection: Binding(
                        get: { library.displayMode },
                        set: { newMode in
                            // Use an explicit MainActor call instead of a method
                            // reference; this avoids the Swift 6.3.3 IRGen crash.
                            engine.setAssignmentMode(newMode)
                        }
                    )
                ) {
                    Text("Same on all displays").tag(DisplayAssignmentMode.sameOnAll)
                    Text("Different per display").tag(DisplayAssignmentMode.independent)
                }
                Text("Open the Displays section in Studio to assign wallpapers individually.").font(.caption).foregroundStyle(.secondary)
            }
        }.padding(24)
    }

    private var libraryPage: some View {
        Form {
            Section("Local library") {
                LabeledContent("Wallpapers") { Text("\(library.items.count)") }
                LabeledContent("Storage location") { Text("Application Support / Studio / Media").foregroundStyle(.secondary) }
                LabeledContent("Storage management") { Text("Removal and cache controls are not available yet.").foregroundStyle(.tertiary) }
            }
            Section {
                Text("Imported media is copied into Studio’s managed library. Original files are not modified.").foregroundStyle(.secondary)
            }
        }.padding(24)
    }

    private var sourcesPage: some View {
        Form {
            Section("Community discovery") {
                LabeledContent("Wallhaven") { Text("SFW search, on demand") }
                LabeledContent("External downloads") { Text("Not copied into your library without an explicit import") }
                LabeledContent("Reddit") { Text("Outbound browser searches only") }
            }
            Section {
                Text("Wallhaven results link to their source pages. A listing does not grant Studio rights to redistribute the image.").foregroundStyle(.secondary)
            }
        }.padding(24)
    }

    private var widgetsPage: some View {
        Form {
            Section("WidgetKit") {
                LabeledContent("Available") { Text("Clock & Date · Favourite Wallpaper · Countdown") }
                Toggle("Set a countdown date", isOn: Binding(get: { countdownEnabled }, set: { enabled in
                    countdownEnabled = enabled
                    WidgetSharedData.setCountdownDate(enabled ? countdownTarget : nil)
                }))
                DatePicker("Countdown to", selection: $countdownTarget, in: Date.now..., displayedComponents: [.date])
                    .datePickerStyle(.compact).disabled(!countdownEnabled)
                    .onChange(of: countdownTarget) { _, date in if countdownEnabled { WidgetSharedData.setCountdownDate(date) } }
                Text("Add Studio widgets from Edit Widgets on the desktop. macOS controls widget placement and refresh timing.").font(.caption).foregroundStyle(.secondary)
            }
        }.padding(24)
    }

    private var privacyPage: some View {
        Form {
            Section("Privacy") {
                LabeledContent("Analytics") { Text("None") }
                LabeledContent("Network") { Text("Community searches and remote preview thumbnails only") }
                LabeledContent("Local media") { Text("Stored in this Mac’s Application Support folder") }
            }
        }.padding(24)
    }

    private var aboutPage: some View {
        Form {
            Section("Studio") {
                LabeledContent("Version") { Text("Development build") }
                LabeledContent("Platform") { Text("macOS 14 or later") }
                Text("Studio is an independently engineered native Mac application. WallFlow and LiveWall are research references only.").foregroundStyle(.secondary)
            }
        }.padding(24)
    }
}
