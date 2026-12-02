import SwiftUI

struct DisplaysManagerView: View {
    @ObservedObject var library: Library
    @ObservedObject var engine: DesktopEngine
    @ObservedObject private var topology: DisplayTopologyManager
    @AppStorage("studio.newDisplayPolicy") private var newDisplayPolicy = NewDisplayPolicy.usePrimary.rawValue
    @State private var selectedDisplayID: String?

    init(library: Library, engine: DesktopEngine) {
        self.library = library
        self.engine = engine
        _topology = ObservedObject(wrappedValue: engine.topology)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 25) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("Displays").font(.system(size: 34, weight: .medium, design: .serif))
                    Text("Choose one wallpaper for every screen or build a different atmosphere on each display.").font(.title3).foregroundStyle(.secondary)
                }
                Picker(
                    "Wallpaper mode",
                    selection: Binding(
                        get: { library.displayMode },
                        set: { newMode in
                            // Keep this as an explicit closure. Passing the
                            // MainActor-isolated method as a function value
                            // triggers an IRGen crash in the Xcode 26.6 CI toolchain.
                            engine.setAssignmentMode(newMode)
                        }
                    )
                ) {
                    Text("Same on all displays").tag(DisplayAssignmentMode.sameOnAll)
                    Text("Different per display").tag(DisplayAssignmentMode.independent)
                }.pickerStyle(.segmented).frame(maxWidth: 520)

                displayMap

                if topology.displays.isEmpty {
                    ContentUnavailableView("No displays found", systemImage: "display", description: Text("Connect a display, then choose Refresh to check the current topology."))
                    Button("Refresh Displays") { topology.refresh() }
                } else {
                    VStack(alignment: .leading, spacing: 14) {
                        Text("Connected displays").font(.title2.weight(.semibold))
                        ForEach(topology.displays) { display in displayRow(display) }
                    }
                }

                Form {
                    Section("When a new display connects") {
                        Picker("Default wallpaper", selection: $newDisplayPolicy) {
                            ForEach(NewDisplayPolicy.allCases, id: \.rawValue) { policy in Text(policy.title).tag(policy.rawValue) }
                        }
                        Text("Saved assignments are kept when a display disconnects. Studio restores an assignment when its display identity can be matched reliably.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }.formStyle(.grouped).frame(maxWidth: 680)

                if let issue = engine.errorMessage {
                    Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.callout)
                }
            }.padding(32).frame(maxWidth: 1120, alignment: .leading).frame(maxWidth: .infinity, alignment: .center)
        }
    }

    private var displayMap: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Display arrangement").font(.title2.weight(.semibold))
                Spacer()
                Button("Refresh") { topology.refresh() }.buttonStyle(.borderless)
            }
            GeometryReader { proxy in
                let bounds = mapBounds
                let horizontal = max(bounds.width, 1)
                let vertical = max(bounds.height, 1)
                let scale = min((proxy.size.width - 28) / horizontal, (proxy.size.height - 28) / vertical)
                ZStack(alignment: .topLeading) {
                    ForEach(topology.displays) { display in
                        let x = (display.frameX - bounds.minX) * scale + 14
                        let y = (bounds.maxY - display.frameY - display.frameHeight) * scale + 14
                        let width = max(display.frameWidth * scale, 78)
                        let height = max(display.frameHeight * scale, 56)
                        Button { selectedDisplayID = display.id } label: {
                            VStack(spacing: 5) {
                                Image(systemName: display.isBuiltIn ? "laptopcomputer" : "display")
                                    .font(.system(size: 18, weight: .medium))
                                Text(display.name).font(.caption.weight(.semibold)).lineLimit(1)
                                Text(library.items.first(where: { $0.id == assignedID(for: display) })?.name ?? "No wallpaper")
                                    .font(.caption2).lineLimit(1).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(Color(nsColor: .controlBackgroundColor).opacity(0.86), in: RoundedRectangle(cornerRadius: 9))
                            .overlay(RoundedRectangle(cornerRadius: 9).stroke(selectedDisplayID == display.id ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: selectedDisplayID == display.id ? 2 : 1))
                        }
                        .buttonStyle(.plain)
                        .frame(width: width, height: height)
                        .offset(x: x, y: y)
                        .help("Select \(display.name)")
                    }
                }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(height: 240)
            .padding(10)
            .background(Color(nsColor: .underPageBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            Text("Map layout follows macOS display geometry. Positions are shown for selection only; arrange displays in System Settings.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var mapBounds: CGRect {
        guard let first = topology.displays.first else { return .zero }
        return topology.displays.dropFirst().reduce(CGRect(x: first.frameX, y: first.frameY, width: first.frameWidth, height: first.frameHeight)) { partial, display in
            partial.union(CGRect(x: display.frameX, y: display.frameY, width: display.frameWidth, height: display.frameHeight))
        }
    }

    private func displayRow(_ display: StudioDisplay) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 7) {
                        Text(display.name).font(.headline)
                        if display.isPrimary { Text("Primary").font(.caption2.weight(.semibold)).padding(.horizontal, 7).padding(.vertical, 3).background(.secondary.opacity(0.12), in: Capsule()) }
                        Text(display.isBuiltIn ? "Built-in" : "External").font(.caption).foregroundStyle(.secondary)
                    }
                    Text("\(display.resolutionLabel) · \(display.backingScale, specifier: "%.1f")× scale\(display.refreshRate.map { " · \(Int($0)) Hz" } ?? "")")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let state = engine.displayPlaybackStates[display.id], state != .unassigned {
                    Label(state.title, systemImage: state.isActuallyPlaying ? "play.fill" : (state == .failed ? "exclamationmark.triangle" : "pause.fill"))
                        .font(.caption).foregroundStyle(state == .failed ? .orange : .secondary)
                }
                if library.displayMode == .independent {
                    Button { engine.togglePlayback(on: display) } label: {
                        Image(systemName: engine.wantsPlayback(on: display) ? "pause.fill" : "play.fill")
                    }.buttonStyle(.bordered).help(engine.wantsPlayback(on: display) ? "Pause this display" : "Play this display")
                }
            }

            Picker("Wallpaper", selection: Binding(get: { assignedID(for: display) }, set: { id in
                guard let id else { return }
                guard let item = library.items.first(where: { $0.id == id }) else { return }
                if library.displayMode == .sameOnAll { engine.apply(item, from: library) }
                else { engine.apply(item, to: display, from: library) }
            })) {
                Text("Choose a wallpaper").tag(Optional<UUID>.none)
                ForEach(library.items) { item in Text("\(item.name) · \(item.kind)").tag(Optional(item.id)) }
            }
            .disabled(library.items.isEmpty)

            Picker("Scaling", selection: Binding(get: { library.assignment(for: display, connectedDisplays: topology.displays)?.scaling ?? .fill }, set: { engine.setScaling($0, on: display) })) {
                ForEach(WallpaperScaling.allCases, id: \.rawValue) { scaling in Text(scaling.title).tag(scaling) }
            }.pickerStyle(.segmented).frame(maxWidth: 300)

            if let message = engine.displayErrors[display.id] {
                Label(message, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange)
            }
            if let current = library.items.first(where: { $0.id == assignedID(for: display) }) {
                HStack {
                    Label(current.kind == "Video" ? "Live video" : "Still image", systemImage: current.kind == "Video" ? "video" : "photo")
                    Spacer()
                    Button("Apply everywhere") { engine.apply(current, from: library) }.buttonStyle(.borderless)
                }.font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.55), in: RoundedRectangle(cornerRadius: 12))
    }

    private func assignedID(for display: StudioDisplay) -> UUID? {
        if library.displayMode == .sameOnAll { return library.activeID }
        return library.assignment(for: display, connectedDisplays: topology.displays)?.wallpaperID
    }

}
