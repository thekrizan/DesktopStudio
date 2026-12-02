import SwiftUI
import AppKit
import ImageIO
import UniformTypeIdentifiers

private struct DesktopScenePackageFile: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }
    let package: DesktopScenePackage

    init(package: DesktopScenePackage) { self.package = package }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else {
            throw CocoaError(.fileReadCorruptFile)
        }
        package = try JSONDecoder().decode(DesktopScenePackage.self, from: data).validated()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return FileWrapper(regularFileWithContents: try encoder.encode(package))
    }
}

enum StudioSection: String, Hashable, CaseIterable, Identifiable {
    case discover = "Discover"
    case library = "My Library"
    case collections = "Collections"
    case widgets = "Widgets"
    case community = "Community"
    case displays = "Displays"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .discover: "sparkles"
        case .library: "square.grid.2x2"
        case .collections: "rectangle.stack"
        case .widgets: "widget.small"
        case .community: "globe"
        case .displays: "display.2"
        }
    }
}

struct DiscoverView: View {
    @ObservedObject var library: Library
    @ObservedObject var engine: DesktopEngine
    @ObservedObject var desktopWidgets: DesktopWidgetManager
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @AppStorage("studio.appearance") private var appearance = "System"
    @AppStorage("studio.accent") private var accent = "Sage"
    @State private var section: StudioSection = .discover
    @State private var searchText = ""
    @State private var isLibraryDropTargeted = false
    @State private var category = "All"
    @State private var mediaFilter = "All"
    @State private var favoritesOnly = false
    @State private var sortMode = "Recently added"
    @State private var selectedWallpaper: Wallpaper?
    @State private var selectedCollectionID: UUID?
    @State private var collectionEditor: CollectionEditorContext?
    @State private var collectionToDelete: WallpaperCollection?
    @State private var isNamingScene = false
    @State private var sceneNameDraft = ""
    @State private var saveCurrentSceneAsCopy = false
    @State private var isImportingScenePackage = false
    @State private var isExportingScenePackage = false
    @State private var scenePackageToExport: DesktopScenePackageFile?
    @State private var widgetQuery = ""
    @State private var widgetCategory = "Featured"
    @State private var widgetSize: StudioWidgetSize = .medium
    @State private var widgetPalette: StudioWidgetPalette = .followScene
    @State private var widgetMaterial: StudioWidgetMaterial = .frosted
    @State private var selectedGalleryKind: DesktopWidgetKind = .clockDate

    private var studioAccent: Color {
        accent == "Copper" ? Color(red: 0.71, green: 0.54, blue: 0.40) : Color(red: 0.63, green: 0.67, blue: 0.55)
    }

    private var studioCategories: [String] {
        availableStudioCategories(library: library)
    }

    private var galleryKinds: [DesktopWidgetKind] {
        DesktopWidgetManager.supportedKinds.filter { kind in
            let categoryMatches: Bool
            switch widgetCategory {
            case "Featured": categoryMatches = [.clockDate, .weather, .calendarAgenda, .nowPlaying, .cpuMonitor].contains(kind)
            case "Time & Date": categoryMatches = [.clockDate, .worldClock, .countdown, .focusTimer].contains(kind)
            case "Productivity": categoryMatches = [.focusTimer, .countdown, .notes, .tasks, .appLauncher].contains(kind)
            case "Calendar": categoryMatches = kind == .calendarAgenda
            case "Weather & Astronomy": categoryMatches = [.weather, .sunMoon].contains(kind)
            case "System": categoryMatches = [.cpuMonitor, .memoryMonitor, .networkMonitor, .storageMonitor, .batteryPower].contains(kind)
            case "Music & Media": categoryMatches = [.nowPlaying, .audioVisualiser].contains(kind)
            case "Photos & Inspiration": categoryMatches = [.photoFrame, .dailyInspiration].contains(kind)
            case "Developer Tools": categoryMatches = kind == .developerStatus
            default: categoryMatches = true
            }
            return categoryMatches && (widgetQuery.isEmpty || kind.title.localizedCaseInsensitiveContains(widgetQuery) || kind.galleryDescription.localizedCaseInsensitiveContains(widgetQuery))
        }.sorted { $0.title < $1.title }
    }

    private var localItems: [Wallpaper] {
        library.items.filter { item in
            let textMatch = searchText.isEmpty || item.name.localizedCaseInsensitiveContains(searchText)
            let categoryMatch = category == "All" || item.category == category
            let typeMatch = mediaFilter == "All" || item.kind == mediaFilter
            let favoriteMatch = !favoritesOnly || item.isFavorite
            return textMatch && categoryMatch && typeMatch && favoriteMatch
        }.sorted {
            switch sortMode {
            case "Name": $0.name.localizedStandardCompare($1.name) == .orderedAscending
            case "Oldest added": $0.addedAt < $1.addedAt
            case "Resolution": ($0.width * $0.height) > ($1.width * $1.height)
            default: $0.addedAt > $1.addedAt
            }
        }
    }

    var body: some View {
        NavigationSplitView {
            List(selection: $section) {
                ForEach(StudioSection.allCases) { destination in
                    Label(destination.rawValue, systemImage: destination.symbol).tag(destination)
                }
                Spacer(minLength: 12)
                SettingsLink { Label("Settings", systemImage: "gearshape") }
                    .listRowSeparator(.hidden)
            }
            .listStyle(.sidebar)
            .navigationTitle("Studio")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { ImportCoordinator.present(library: library) } label: {
                        Label("Import Wallpapers", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.regular)
                    .disabled(library.isImporting)
                }
            }
        } detail: {
            Group {
                switch section {
                case .discover: discoverScreen
                case .library: libraryScreen
                case .collections: collectionsScreen
                case .widgets: widgetsScreen
                case .community: CommunityView(query: $searchText)
                case .displays: DisplaysManagerView(library: library, engine: engine)
                }
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .preferredColorScheme(appearance == "System" ? nil : appearance == "Dark" ? .dark : .light)
        .tint(studioAccent)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if library.isImporting || library.importSummary != nil {
                importFeedback.padding(.horizontal, 22).padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .searchable(text: $searchText, placement: .toolbar, prompt: section == .community ? "Search Wallhaven" : "Search wallpapers")
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { openWindow(id: "desktop-host-lab") } label: {
                    Label("Desktop Host Lab", systemImage: "macwindow.on.rectangle")
                }
                .help("Open the isolated desktop window host experiment")
            }
        }
        .onChange(of: section) { _, _ in searchText = "" }
        .onAppear { reconcileDesktopWidgetWindows() }
        .onChange(of: desktopWidgets.activeScene?.widgets.map(\.id) ?? []) { oldWidgetIDs, newWidgetIDs in
            let oldIDs = Set(oldWidgetIDs)
            let newIDs = Set(newWidgetIDs)
            for widgetID in oldIDs.subtracting(newIDs) {
                closeDesktopWidgetWindow(widgetID)
            }
            reconcileDesktopWidgetWindows()
        }
        .onChange(of: desktopWidgets.activeScene?.id) { _, _ in
            if let scene = desktopWidgets.activeScene { applySceneWallpapers(scene) }
            reconcileDesktopWidgetWindows()
        }
        .onChange(of: engine.topology.displays.map(\.id)) { _, _ in
            reconcileDesktopWidgetWindows()
        }
        .sheet(item: $selectedWallpaper) { item in
            WallpaperDetailView(item: item, library: library, engine: engine)
        }
        .sheet(item: $collectionEditor) { context in
            CollectionNameEditor(initialName: context.collection?.name ?? "") { name in
                do {
                    if let collection = context.collection { try library.renameCollection(collection.id, to: name) }
                    else if let created = try library.createCollection(named: name) { selectedCollectionID = created.id }
                } catch { library.importError = error.localizedDescription }
            }
        }
        .confirmationDialog("Delete this collection?", isPresented: Binding(get: { collectionToDelete != nil }, set: { if !$0 { collectionToDelete = nil } }), presenting: collectionToDelete) { collection in
            Button("Delete Collection", role: .destructive) {
                do { try library.deleteCollection(collection.id); if selectedCollectionID == collection.id { selectedCollectionID = nil } }
                catch { library.importError = error.localizedDescription }
                collectionToDelete = nil
            }
            Button("Cancel", role: .cancel) { collectionToDelete = nil }
        } message: { collection in Text("“\(collection.name)” will be removed. Wallpapers remain in My Library.") }
        .alert("Couldn’t import wallpaper", isPresented: Binding(get: { library.importError != nil }, set: { if !$0 { library.importError = nil } })) {
            Button("OK") { library.importError = nil }
        } message: { Text(library.importError ?? "") }
        .fileImporter(isPresented: $isImportingScenePackage, allowedContentTypes: [.json], allowsMultipleSelection: false) { result in
            importScenePackage(from: result)
        }
        .fileExporter(isPresented: $isExportingScenePackage, document: scenePackageToExport,
                      contentType: .json, defaultFilename: scenePackageToExport?.package.id ?? "Studio-Scene") { result in
            if case .failure(let error) = result {
                desktopWidgets.setSceneNotice("Scene export failed: \(error.localizedDescription)")
            }
            scenePackageToExport = nil
        }
    }

    private var featuredWallpaper: Wallpaper? {
        if let active = library.items.first(where: { $0.id == library.activeID && $0.kind == "Video" }) {
            return active
        }
        return library.items.first(where: { $0.kind == "Video" })
    }

    private var videoWallpapers: [Wallpaper] {
        Array(library.items.filter { $0.kind == "Video" }.prefix(8))
    }

    private var recentWallpapers: [Wallpaper] {
        Array(library.items.prefix(8))
    }

    private var favoriteWallpapers: [Wallpaper] {
        Array(library.items.filter(\.isFavorite).prefix(8))
    }

    private var discoverFeaturedContent: some View {
        Group {
            if let featuredWallpaper {
                featuredHero(featuredWallpaper)
            } else {
                welcomeHero
            }
        }
    }

    private var discoverLocalHighlights: some View {
        VStack(alignment: .leading, spacing: 30) {
            if !videoWallpapers.isEmpty {
                wallpaperSection(
                    "Live wallpapers in your library",
                    subtitle: "Videos saved in your local library",
                    items: videoWallpapers
                )
            }
            if !library.items.isEmpty {
                wallpaperSection(
                    "Recently added",
                    subtitle: "From your Studio library",
                    items: recentWallpapers
                )
                wallpaperSection(
                    "Your favourites",
                    subtitle: "A little closer to home",
                    items: favoriteWallpapers
                )
            }
        }
    }

    private var discoverCommunityCallout: some View {
        HStack {
            VStack(alignment: .leading, spacing: 7) {
                Text("Beyond your library").font(.title2.weight(.semibold))
                Text("Browse community wallpapers with their original source and creator details.")
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button("Explore Community") { section = .community }
                .buttonStyle(.bordered)
        }
        .padding(.top, 4)
    }

    private var discoverCatalogue: some View {
        LiveWallpaperCatalogueSection(
            library: library,
            engine: engine,
            selectedCategory: category
        )
    }

    private var discoverScreen: AnyView {
        AnyView(
            ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                discoverFeaturedContent
                discoverLocalHighlights
                categoryBrowser
                discoverCatalogue
                discoverCommunityCallout
            }
            .padding(32)
            .frame(maxWidth: 1500, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
            .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: category)
        )
    }

    private var welcomeHero: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 22).fill(LinearGradient(colors: [Color(red: 0.23, green: 0.27, blue: 0.22), Color(red: 0.11, green: 0.13, blue: 0.11)], startPoint: .topTrailing, endPoint: .bottomLeading))
            HStack {
                VStack(alignment: .leading, spacing: 15) {
                    Text("A DESKTOP, REIMAGINED").font(.caption.weight(.semibold)).tracking(1.7).foregroundStyle(Color(red: 0.72, green: 0.76, blue: 0.64))
                    Text("Find your\natmosphere.").font(.system(size: 43, weight: .medium, design: .serif)).lineSpacing(-2)
                Text("A considered home for moving images and the details that make your Mac yours.").font(.title3).foregroundStyle(.secondary).frame(maxWidth: 470, alignment: .leading)
                    HStack(spacing: 12) {
                        Button { ImportCoordinator.present(library: library) } label: { Label("Import Wallpapers", systemImage: "square.and.arrow.down") }
                            .buttonStyle(.borderedProminent).tint(studioAccent).disabled(library.isImporting)
                        Button("Browse Community") { section = .community }.buttonStyle(.bordered)
                    }.padding(.top, 8)
                }
                Spacer(minLength: 20)
                Image(systemName: "mountain.2.fill")
                    .resizable().scaledToFit().symbolRenderingMode(.palette)
                    .foregroundStyle(Color(red: 0.62, green: 0.68, blue: 0.54), Color(red: 0.18, green: 0.23, blue: 0.18))
                    .frame(width: 220, height: 175).padding(.trailing, 48)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 38).padding(.vertical, 34)
        }
        .frame(height: 315)
        .clipShape(RoundedRectangle(cornerRadius: 22))
        .overlay(alignment: .topTrailing) {
            Text("STUDIO  /  DESKTOP ART").font(.caption2.weight(.medium)).tracking(1.2).foregroundStyle(.secondary).padding(24)
        }
    }

    private func featuredHero(_ item: Wallpaper) -> some View {
        ZStack(alignment: .bottomLeading) {
            heroArtwork(item).frame(maxWidth: .infinity).frame(height: 380).clipped()
            LinearGradient(colors: [.clear, .black.opacity(0.76)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 10) {
                Text(item.id == library.activeID ? "ON YOUR DESKTOP" : "FROM YOUR LIBRARY").font(.caption.weight(.semibold)).tracking(1.4).foregroundStyle(.white.opacity(0.8))
                Text(item.name).font(.system(size: 34, weight: .medium, design: .serif)).foregroundStyle(.white)
                Text("\(item.category)  ·  \(item.kind)  ·  \(item.width) × \(item.height)").font(.subheadline).foregroundStyle(.white.opacity(0.8))
                HStack(spacing: 10) {
                    Button { engine.apply(item, from: library) } label: { Label("Apply to Desktop", systemImage: "desktopcomputer") }.buttonStyle(.borderedProminent).tint(studioAccent)
                    Button("View details") { selectedWallpaper = item }.buttonStyle(.bordered).tint(.white)
                }.padding(.top, 4)
            }.padding(28)
        }
        .clipShape(RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(0.08)))
    }

    private var categoryBrowser: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Find a feeling").font(.title2.weight(.semibold))
                    Text("Explore by atmosphere and subject.").foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(library.items.count) in your library").font(.caption).foregroundStyle(.tertiary)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    categoryChip("All", symbol: "square.grid.2x2")
                    ForEach(studioCategories, id: \.self) { value in categoryChip(value, symbol: categorySymbol(value)) }
                }.padding(.vertical, 2)
            }
        }
    }

    private func categoryChip(_ name: String, symbol: String) -> some View {
        Button { category = name == "All" ? "All" : (category == name ? "All" : name) } label: {
            Label(name, systemImage: symbol).font(.subheadline).padding(.horizontal, 13).padding(.vertical, 9)
                .background(category == name || (name == "All" && category == "All") ? studioAccent.opacity(0.18) : Color(nsColor: .controlBackgroundColor), in: Capsule())
                .overlay(Capsule().stroke(category == name ? studioAccent.opacity(0.45) : .clear))
        }.buttonStyle(.plain)
    }

    private var libraryScreen: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 25) {
                HStack(alignment: .bottom, spacing: 20) {
                    pageHeading("My Library", subtitle: "Your wallpapers, organized and ready for the desktop.")
                    Spacer(minLength: 10)
                    Button { ImportCoordinator.present(library: library) } label: {
                        Label("Import Wallpapers", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .disabled(library.isImporting)
                }
                if let loadError = library.loadError {
                    ContentUnavailableView("Library couldn’t be loaded", systemImage: "exclamationmark.triangle",
                                           description: Text(loadError))
                        .frame(maxWidth: .infinity, minHeight: 180)
                }
                categoryBrowser
                HStack(spacing: 8) {
                    ForEach(["All", "Video", "Still"], id: \.self) { value in
                        Button(value) { mediaFilter = value }.buttonStyle(.bordered).tint(mediaFilter == value ? studioAccent : .secondary)
                    }
                    Button { favoritesOnly.toggle() } label: { Label("Favourites", systemImage: favoritesOnly ? "heart.fill" : "heart") }
                        .buttonStyle(.bordered).tint(favoritesOnly ? .pink : .secondary)
                    Spacer()
                    Menu("Sort: \(sortMode)") {
                        ForEach(["Recently added", "Oldest added", "Name", "Resolution"], id: \.self) { value in
                            Button(value) { sortMode = value }
                        }
                    }
                }
                Text("\(localItems.count) wallpapers").font(.caption).foregroundStyle(.secondary)
                if localItems.isEmpty {
                    ContentUnavailableView(searchText.isEmpty ? "Your gallery starts here" : "No matches", systemImage: "photo.on.rectangle.angled", description: Text(searchText.isEmpty ? "Import a still or video. Your wallpapers stay on this Mac." : "Try another search or filter."))
                        .frame(maxWidth: .infinity, minHeight: 310)
                } else {
                    wallpaperGrid(localItems)
                }
            }.padding(32).frame(maxWidth: 1500, alignment: .leading).frame(maxWidth: .infinity)
        }
        .dropDestination(for: URL.self, action: { urls, _ in
            let files = urls.filter(\.isFileURL)
            guard !files.isEmpty, !library.isImporting else { return false }
            library.beginImport(files)
            return true
        }, isTargeted: { isLibraryDropTargeted = $0 })
        .overlay {
            if isLibraryDropTargeted {
                RoundedRectangle(cornerRadius: 18)
                    .strokeBorder(studioAccent.opacity(0.85), style: StrokeStyle(lineWidth: 2, dash: [8, 5]))
                    .background(studioAccent.opacity(0.08), in: RoundedRectangle(cornerRadius: 18))
                    .overlay {
                        Label("Drop wallpapers to import", systemImage: "square.and.arrow.down")
                            .font(.title3.weight(.semibold)).padding(.horizontal, 20).padding(.vertical, 13)
                            .background(.regularMaterial, in: Capsule())
                    }
                    .padding(12)
                    .allowsHitTesting(false)
            }
        }
    }

    @ViewBuilder private var importFeedback: some View {
        if let progress = library.importProgress, library.isImporting {
            HStack(spacing: 12) {
                ProgressView().controlSize(.small)
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(progress.phase) · \(min(progress.completed + 1, progress.total)) of \(progress.total)")
                        .font(.subheadline.weight(.semibold))
                    Text(progress.filename).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 8)
                Button("Cancel") { library.cancelImport() }
                    .buttonStyle(.bordered).disabled(progress.phase == "Cancelling…")
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: 620)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(.primary.opacity(0.08)))
            .shadow(color: .black.opacity(0.12), radius: 18, y: 6)
        } else if let summary = library.importSummary {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: summary.hasPrefix("Imported") ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                    .foregroundStyle(summary.hasPrefix("Imported") ? .green : .orange)
                    .padding(.top, 2)
                Text(summary).font(.subheadline).lineLimit(5)
                Spacer(minLength: 6)
                Button { library.dismissImportSummary() } label: { Image(systemName: "xmark") }
                    .buttonStyle(.plain).help("Dismiss import result")
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .frame(maxWidth: 620)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(.primary.opacity(0.08)))
            .shadow(color: .black.opacity(0.12), radius: 18, y: 6)
        }
    }

    private var collectionsScreen: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                if let collection = library.collections.first(where: { $0.id == selectedCollectionID }) {
                    collectionDetail(collection)
                } else {
                    HStack(alignment: .bottom) {
                        pageHeading("Collections", subtitle: "Gather wallpapers around a place, palette, or passing mood.")
                        Spacer()
                        Button { collectionEditor = CollectionEditorContext(collection: nil) } label: { Label("New Collection", systemImage: "plus") }.buttonStyle(.borderedProminent)
                    }
                    if library.collections.isEmpty {
                        ContentUnavailableView("Make a collection of your own", systemImage: "rectangle.stack", description: Text("Bring together wallpapers from your local library. Your files stay in place when you organize them."))
                            .frame(maxWidth: .infinity, minHeight: 310)
                        Button { collectionEditor = CollectionEditorContext(collection: nil) } label: { Label("Create Collection", systemImage: "plus") }.buttonStyle(.bordered)
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 240), spacing: 16)], alignment: .leading, spacing: 16) {
                            ForEach(library.collections) { collection in collectionTile(collection) }
                        }
                    }
                }
            }.padding(32).frame(maxWidth: 1200, alignment: .leading).frame(maxWidth: .infinity)
        }
    }

    private func collectionTile(_ collection: WallpaperCollection) -> some View {
        Button { selectedCollectionID = collection.id } label: {
            VStack(alignment: .leading, spacing: 12) {
                ZStack {
                    if let item = library.wallpapers(in: collection).first, let url = library.poster(for: item), let image = PosterImageCache.image(for: url) {
                        Image(nsImage: image).resizable().scaledToFill()
                    } else { Rectangle().fill(Color(nsColor: .controlBackgroundColor)).overlay(Image(systemName: "rectangle.stack").font(.largeTitle).foregroundStyle(.tertiary)) }
                }.frame(height: 145).frame(maxWidth: .infinity).clipped().clipShape(RoundedRectangle(cornerRadius: 11))
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(collection.name).font(.headline).lineLimit(1)
                        Text("\(collection.wallpaperIDs.count) wallpapers").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Menu {
                        Button("Rename…") { collectionEditor = CollectionEditorContext(collection: collection) }
                        Button("Delete Collection…", role: .destructive) { collectionToDelete = collection }
                    } label: { Image(systemName: "ellipsis.circle").font(.title3) }
                    .menuStyle(.borderlessButton).help("Collection actions")
                }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func collectionDetail(_ collection: WallpaperCollection) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack {
                Button { selectedCollectionID = nil } label: { Label("Collections", systemImage: "chevron.left") }.buttonStyle(.plain)
                Spacer()
                Menu {
                    Button("Rename…") { collectionEditor = CollectionEditorContext(collection: collection) }
                    Button("Delete Collection…", role: .destructive) { collectionToDelete = collection }
                } label: { Image(systemName: "ellipsis.circle").font(.title3) }
            }
            pageHeading(collection.name, subtitle: "\(library.wallpapers(in: collection).count) wallpapers")
            HStack {
                Button {
                    if let first = library.wallpapers(in: collection).first { engine.apply(first, from: library) }
                } label: { Label("Apply Collection", systemImage: "desktopcomputer") }
                .buttonStyle(.borderedProminent).disabled(collection.wallpaperIDs.isEmpty)
                Button {
                    if let next = library.shuffle(in: collection, excluding: library.activeID) { engine.apply(next, from: library) }
                } label: { Label("Shuffle", systemImage: "shuffle") }.buttonStyle(.bordered).disabled(collection.wallpaperIDs.count < 2)
                Menu("Add Wallpaper") {
                    if library.items.isEmpty { Text("Import wallpapers first") }
                    ForEach(library.items) { item in
                        Button(item.name) {
                            do { try library.add(item.id, to: collection.id) }
                            catch { library.importError = error.localizedDescription }
                        }.disabled(collection.wallpaperIDs.contains(item.id))
                    }
                }.disabled(library.items.isEmpty)
            }
            let collectionItems = library.wallpapers(in: collection)
            if collectionItems.isEmpty {
                ContentUnavailableView("This collection is empty", systemImage: "photo.on.rectangle.angled", description: Text("Add wallpapers from your local library to start a set."))
                    .frame(maxWidth: .infinity, minHeight: 240)
            } else {
                VStack(spacing: 8) {
                    ForEach(Array(collectionItems.enumerated()), id: \.element.id) { index, item in
                        CollectionWallpaperRow(item: item, posterURL: library.poster(for: item), canMoveUp: index > 0, canMoveDown: index < collectionItems.count - 1, open: { selectedWallpaper = item }, apply: { engine.apply(item, from: library) }, moveUp: {
                            do { try library.moveWallpaper(in: collection.id, from: index, to: index - 1) } catch { library.importError = error.localizedDescription }
                        }, moveDown: {
                            do { try library.moveWallpaper(in: collection.id, from: index, to: index + 1) } catch { library.importError = error.localizedDescription }
                        }, remove: {
                            do { try library.remove(item.id, from: collection.id) } catch { library.importError = error.localizedDescription }
                        })
                    }
                }
            }
        }
    }

    private var widgetsScreen: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                pageHeading("Desktop Widgets", subtitle: "Place a small set of useful, native widgets across your displays.")
                desktopWidgetManagerSection
                VStack(alignment: .leading, spacing: 12) {
                    Text("WidgetKit").font(.title3.weight(.semibold))
                    Text("These system-managed widgets use macOS placement and refresh scheduling.").font(.callout).foregroundStyle(.secondary)
                    HStack(alignment: .top, spacing: 18) {
                        widgetGalleryCard("Clock & Date", sizes: "Small · Medium · Large") { widgetPreview }
                        widgetGalleryCard("Favourite Wallpaper", sizes: "Small · Medium · Large") { favoriteWidgetPreview }
                        widgetGalleryCard("Countdown", sizes: "Small · Medium · Large") { countdownWidgetPreview }
                    }
                }
                Label("Your favourite image and countdown date are shared with the widget extension through Studio’s private App Group.", systemImage: "lock.shield")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.padding(32).frame(maxWidth: 1200, alignment: .leading).frame(maxWidth: .infinity)
        }
    }

    private var desktopWidgetManagerSection: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Widget Gallery").font(.title3.weight(.semibold))
                    Text("Explore all 20 first-party widgets, choose a size and appearance, then add to a display.").font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button(desktopWidgets.isEditing ? "Done Editing" : "Edit Desktop") {
                    desktopWidgets.isEditing.toggle()
                }.buttonStyle(.bordered).disabled(desktopWidgets.persistenceError != nil)
            }

            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("Search widgets", text: $widgetQuery).textFieldStyle(.plain)
                Picker("Category", selection: $widgetCategory) {
                    ForEach(["Featured", "Time & Date", "Productivity", "Calendar", "Weather & Astronomy", "System", "Music & Media", "Photos & Inspiration", "Developer Tools"], id: \.self) { Text($0) }
                }.labelsHidden().frame(width: 190)
            }.padding(10).background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))

            let matches = galleryKinds
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 205), spacing: 12)], spacing: 12) {
                ForEach(matches) { kind in
                    galleryKindCard(kind)
                }
            }
            if matches.isEmpty { ContentUnavailableView.search(text: widgetQuery) }
            HStack(spacing: 12) {
                Picker("Size", selection: $widgetSize) {
                    ForEach(selectedGalleryKind.sizePresets) { Text($0.rawValue).tag($0) }
                }.frame(width: 140)
                Picker("Palette", selection: $widgetPalette) {
                    ForEach(StudioWidgetPalette.allCases) { Text($0.rawValue).tag($0) }
                }.frame(width: 170)
                Picker("Material", selection: $widgetMaterial) {
                    ForEach(StudioWidgetMaterial.allCases) { Text($0.rawValue).tag($0) }
                }.frame(width: 160)
                Spacer()
                Menu("Add to Display") {
                    ForEach(engine.topology.displays) { display in
                        Button(display.name) {
                            guard let id = desktopWidgets.add(selectedGalleryKind, size: widgetSize, on: display.id) else { return }
                            desktopWidgets.updateConfiguration(["studio.palette": widgetPalette.rawValue, "studio.material": widgetMaterial.rawValue], for: id)
                            openDesktopWidgetWindow(id)
                        }
                    }
                }.buttonStyle(.borderedProminent).disabled(engine.topology.displays.isEmpty || desktopWidgets.persistenceError != nil || !selectedGalleryKind.sizePresets.contains(widgetSize))
            }
            HStack(spacing: 18) {
                DesktopWidgetGalleryPreview(kind: selectedGalleryKind, size: widgetSize, palette: widgetPalette,
                                            material: widgetMaterial, manager: desktopWidgets, library: library,
                                            topology: engine.topology, engine: engine,
                                            displayID: engine.topology.displays.first?.id ?? UUID().uuidString)
                VStack(alignment: .leading, spacing: 7) {
                    Label("Live renderer preview", systemImage: "play.rectangle").font(.subheadline.weight(.semibold))
                    Text(selectedGalleryKind.galleryDescription).font(.callout).foregroundStyle(.secondary)
                    Text("Uses the widget’s real SwiftUI renderer. Data stays genuine: service-backed widgets show loading or unavailable states until a source is configured. No sample appointments or system readings are invented.")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: 320, alignment: .leading)
            }

            if !desktopWidgets.document.scenes.isEmpty {
                HStack(spacing: 12) {
                    Picker("Desktop Scene", selection: Binding<UUID>(
                        get: { desktopWidgets.activeScene?.id ?? desktopWidgets.document.scenes[0].id },
                        set: { _ = desktopWidgets.activateScene($0) }
                    )) {
                        ForEach(desktopWidgets.document.scenes) { scene in
                            Text(scene.name).tag(scene.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(maxWidth: 250)

                    Button("Save as New…") {
                        sceneNameDraft = "\(desktopWidgets.activeScene?.name ?? "My Desktop") Copy"
                        saveCurrentSceneAsCopy = true
                        isNamingScene = true
                    }
                    .buttonStyle(.bordered)
                    .disabled(desktopWidgets.activeScene == nil || desktopWidgets.persistenceError != nil)

                    Button("Export…") { prepareScenePackageExport() }
                        .buttonStyle(.bordered)
                        .disabled(desktopWidgets.activeScene == nil || desktopWidgets.persistenceError != nil)

                    Button("Import…") { isImportingScenePackage = true }
                        .buttonStyle(.bordered)
                        .disabled(engine.topology.displays.isEmpty || desktopWidgets.persistenceError != nil)

                    Menu {
                        Button("New Empty Scene…") {
                            sceneNameDraft = "My Desktop"
                            saveCurrentSceneAsCopy = false
                            isNamingScene = true
                        }
                    } label: {
                        Image(systemName: "plus")
                    }
                    .help("Create a Scene")
                    .disabled(desktopWidgets.persistenceError != nil)
                    Spacer(minLength: 0)
                }
            } else {
                Button("Create your first Scene…") {
                    sceneNameDraft = "My Desktop"
                    saveCurrentSceneAsCopy = false
                    isNamingScene = true
                }
                .buttonStyle(.bordered)
                .disabled(desktopWidgets.persistenceError != nil)
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("First-party Scenes").font(.headline)
                ForEach(DesktopScenePackage.firstParty) { package in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(package.name).font(.subheadline.weight(.semibold))
                            Text(package.summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Spacer(minLength: 8)
                        Button("Install") { installScene(package) }
                            .buttonStyle(.bordered).controlSize(.small)
                            .disabled(engine.topology.displays.isEmpty || desktopWidgets.persistenceError != nil)
                    }
                    .padding(10).background(.quaternary.opacity(0.28), in: RoundedRectangle(cornerRadius: 9))
                }
            }

            if let notice = desktopWidgets.sceneNotice {
                Label(notice, systemImage: "info.circle").font(.callout).foregroundStyle(.secondary)
            }

            if let issue = desktopWidgets.persistenceError {
                Label(issue, systemImage: "exclamationmark.triangle.fill").font(.callout).foregroundStyle(.orange)
            }
            if let scene = desktopWidgets.activeScene, !scene.widgets.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Performance for \(scene.name)").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        Spacer()
                        Picker("Performance", selection: Binding(
                            get: { scene.performanceProfile },
                            set: { rawValue in
                                if let profile = DesktopPerformanceProfile(rawValue: rawValue) {
                                    desktopWidgets.setPerformanceProfile(profile)
                                }
                            }
                        )) {
                            ForEach(DesktopPerformanceProfile.allCases) { profile in
                                Text(profile.title).tag(profile.rawValue)
                            }
                        }
                        .pickerStyle(.menu).frame(width: 125)
                    }
                    Text("Controls shared system-monitor sampling; Low Power, thermal, and memory pressure can slow it further.")
                        .font(.caption2).foregroundStyle(.tertiary)
                    ForEach(scene.widgets) { widget in
                        HStack(spacing: 12) {
                            Image(systemName: "widget.small").foregroundStyle(.secondary).frame(width: 26)
                            VStack(alignment: .leading, spacing: 3) {
                                Button(widget.kind.title) { desktopWidgets.selectWidget(widget.id) }.buttonStyle(.plain).font(.headline)
                                Text(engine.topology.displays.first(where: { $0.id == widget.displayID })?.name ?? "Display disconnected")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if desktopWidgets.isWindowOpen(widget.id) {
                                Button("Close") { closeDesktopWidgetWindow(widget.id) }
                                    .buttonStyle(.bordered)
                            } else {
                                Button("Open") { openDesktopWidgetWindow(widget.id) }
                                    .buttonStyle(.bordered)
                                    .disabled(!DesktopWidgetManager.supportedKinds.contains(widget.kind))
                            }
                            Button { desktopWidgets.remove(widget.id) } label: { Image(systemName: "trash") }
                                .buttonStyle(.borderless).help("Remove widget")
                        }
                        .padding(12).background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
                    }
                    if let selected = scene.widgets.first(where: { $0.id == desktopWidgets.selectedWidgetID }) {
                        widgetInspector(selected)
                    }
                }
            } else {
                ContentUnavailableView("No desktop widgets yet", systemImage: "rectangle.on.rectangle.angled",
                                       description: Text("Add a clock, calendar, countdown, focus timer, or note to a connected display."))
            }

            Text("Studio provides 20 first-party desktop widgets, including an opt-in microphone-level visualiser. Weather uses manually entered coordinates only after terms are accepted; Developer Status reads branch and tracked-change data from a repository you select. Sun & Moon uses coordinates you enter and no location permission. Tasks, notes and Daily Inspiration are local. Calendar events appear only after full Calendar access is granted; Now Playing supports Apple Music and Spotify. Desktop layering, Finder interaction and multi-Space behavior still need manual validation.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .onChange(of: selectedGalleryKind) { _, kind in
            if !kind.sizePresets.contains(widgetSize) { widgetSize = kind.sizePresets.first ?? .small }
        }
        .alert("Name this Scene", isPresented: $isNamingScene) {
            TextField("Scene name", text: $sceneNameDraft)
            Button("Cancel", role: .cancel) { }
            Button(saveCurrentSceneAsCopy ? "Save Copy" : "Create Scene") {
                if saveCurrentSceneAsCopy {
                    _ = desktopWidgets.saveActiveSceneAs(named: sceneNameDraft)
                } else {
                    desktopWidgets.createScene(named: sceneNameDraft)
                }
            }
        } message: {
            Text(saveCurrentSceneAsCopy ? "Save the current wallpaper, widget layout, theme and performance profile as a new Scene." : "Create an empty Scene for this desktop layout.")
        }
    }

    private func galleryKindCard(_ kind: DesktopWidgetKind) -> some View {
        let isSelected = selectedGalleryKind == kind
        let sizes = kind.sizePresets.map(\.rawValue).joined(separator: " · ")
        return Button { selectedGalleryKind = kind } label: {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: kind.gallerySymbol).font(.title2).foregroundStyle(studioAccent).frame(width: 34)
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text(kind.title).font(.headline)
                        Spacer()
                        if isSelected { Image(systemName: "checkmark.circle.fill").foregroundStyle(studioAccent) }
                    }
                    Text(kind.galleryDescription).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading).lineLimit(2)
                    Text(sizes).font(.caption2.weight(.medium)).foregroundStyle(.tertiary).lineLimit(1)
                }
            }
            .padding(13).frame(maxWidth: .infinity, minHeight: 86, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 13).fill(isSelected ? studioAccent.opacity(0.13) : Color(nsColor: .quaternaryLabelColor).opacity(0.24))
            }
            .overlay(RoundedRectangle(cornerRadius: 13).stroke(isSelected ? studioAccent.opacity(0.6) : .clear, lineWidth: 1))
        }.buttonStyle(.plain)
    }

    private func widgetInspector(_ widget: DesktopWidgetInstance) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Widget Inspector", systemImage: "slider.horizontal.3").font(.headline)
                Spacer()
                Text(widget.kind.title).font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 12) {
                Picker("Palette", selection: configBinding(widget, key: "studio.palette", fallback: "Follow Scene")) {
                    ForEach(StudioWidgetPalette.allCases) { Text($0.rawValue).tag($0.rawValue) }
                }
                Picker("Material", selection: configBinding(widget, key: "studio.material", fallback: "Frosted")) {
                    ForEach(StudioWidgetMaterial.allCases) { Text($0.rawValue).tag($0.rawValue) }
                }
                Picker("Shape", selection: configBinding(widget, key: "studio.shape", fallback: "Rounded Rectangle")) {
                    ForEach(StudioWidgetShape.allCases) { Text($0.rawValue).tag($0.rawValue) }
                }
                Picker("Typeface", selection: configBinding(widget, key: "studio.typeface", fallback: "SF Pro")) {
                    ForEach(StudioWidgetTypeface.allCases) { Text($0.rawValue).tag($0.rawValue) }
                }
            }
            HStack(spacing: 10) {
                Text("Surface opacity").font(.caption).foregroundStyle(.secondary)
                Slider(value: Binding(get: { Double(widget.configuration["studio.opacity"] ?? "0.82") ?? 0.82 }, set: { value in setConfiguration(widget, key: "studio.opacity", value: String(format: "%.2f", value)) }), in: 0.25...1)
                TextField("Accent hex", text: configBinding(widget, key: "studio.customAccent", fallback: ""))
                    .textFieldStyle(.roundedBorder).frame(width: 125).help("Optional custom accent, for example #A9C4BC")
                if widget.kind == .clockDate {
                    Picker("Clock", selection: configBinding(widget, key: "clock.face", fallback: "Minimal Digital")) {
                        ForEach(["Minimal Digital", "Editorial Digital", "Analogue", "Atmospheric"], id: \.self) { Text($0).tag($0) }
                    }.frame(width: 190)
                    Toggle("24-hour", isOn: boolConfigBinding(widget, key: "clock.24Hour"))
                    Toggle("Seconds", isOn: boolConfigBinding(widget, key: "clock.seconds"))
                }
            }
            if widget.kind == .nowPlaying {
                HStack(spacing: 14) {
                    Picker("Source", selection: configBinding(widget, key: "media.source", fallback: "Automatic")) {
                        ForEach(DesktopMediaSource.allCases) { Text($0.rawValue).tag($0.rawValue) }
                    }.frame(width: 200)
                    Picker("Artwork", selection: configBinding(widget, key: "media.artworkTreatment", fallback: "Full Bleed")) {
                        Text("Full Bleed").tag("Full Bleed")
                        Text("Inset").tag("Inset")
                        Text("Minimal").tag("Minimal")
                    }.frame(width: 180)
                    Text("Automatic mode prefers Spotify when both apps report active playback.")
                        .font(.caption2).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 10) {
                Text("Base font size").font(.caption).foregroundStyle(.secondary)
                Slider(value: Binding(get: { Double(widget.configuration["studio.fontSize"] ?? "13") ?? 13 }, set: { value in setConfiguration(widget, key: "studio.fontSize", value: String(format: "%.0f", value)) }), in: 10...24)
                Text("\(Int(Double(widget.configuration["studio.fontSize"] ?? "13") ?? 13)) pt").font(.caption.monospacedDigit()).frame(width: 45)
            }
            Text("Appearance updates live on the desktop. Settings are stored with this widget in the active Scene.")
                .font(.caption2).foregroundStyle(.tertiary)
        }
        .padding(14).background(.quaternary.opacity(0.32), in: RoundedRectangle(cornerRadius: 12))
    }

    private func configBinding(_ widget: DesktopWidgetInstance, key: String, fallback: String) -> Binding<String> {
        Binding(get: { widget.configuration[key] ?? fallback }, set: { setConfiguration(widget, key: key, value: $0) })
    }

    private func boolConfigBinding(_ widget: DesktopWidgetInstance, key: String) -> Binding<Bool> {
        Binding(get: { widget.configuration[key] == "true" }, set: { setConfiguration(widget, key: key, value: $0 ? "true" : "false") })
    }

    private func setConfiguration(_ widget: DesktopWidgetInstance, key: String, value: String) {
        var config = widget.configuration
        config[key] = value
        desktopWidgets.updateConfiguration(config, for: widget.id)
    }

    private func installScene(_ package: DesktopScenePackage) {
        let displays = engine.topology.displays
        guard !displays.isEmpty else { return }
        let wallpaper = package.resolvedWallpaperContentID.flatMap { contentID in
            library.items.first { $0.sourceContentID == contentID }
        }
        let targets = displays.map { DesktopSceneDisplayTarget(id: $0.id, isPrimary: $0.isPrimary, isBuiltIn: $0.isBuiltIn) }
        guard desktopWidgets.install(package, on: targets, wallpaperID: wallpaper?.id) != nil else {
            desktopWidgets.setSceneNotice("Studio couldn’t install this Scene. The current desktop layout was kept.")
            return
        }
        if wallpaper == nil, package.resolvedWallpaperContentID != nil {
            desktopWidgets.setSceneNotice("\(package.name) was installed, but its wallpaper isn’t in your library. The current wallpaper was kept.")
        }
    }

    private func reconcileDesktopWidgetWindows() {
        let connectedDisplayIDs = Set(engine.topology.displays.map(\.id))
        for widget in desktopWidgets.activeScene?.widgets ?? [] where DesktopWidgetManager.supportedKinds.contains(widget.kind) {
            if connectedDisplayIDs.contains(widget.displayID) {
                // WindowGroup value windows are keyed by widget ID, so repeated
                // reconciliation focuses/reuses a window instead of creating duplicates.
                openDesktopWidgetWindow(widget.id)
            } else {
                closeDesktopWidgetWindow(widget.id)
            }
        }
    }

    private func openDesktopWidgetWindow(_ id: UUID) {
        guard desktopWidgets.requestWindow(id) else { return }
        openWindow(id: "studio-desktop-widget", value: id)
    }

    private func closeDesktopWidgetWindow(_ id: UUID) {
        desktopWidgets.cancelWindowRequest(id)
        dismissWindow(id: "studio-desktop-widget", value: id)
    }

    private func applySceneWallpapers(_ scene: DesktopScene) {
        guard !scene.wallpaperAssignments.isEmpty else {
            if scene.preferredWallpaperContentID != nil {
                desktopWidgets.setSceneNotice("\(scene.name)’s wallpaper isn’t in your library. The current wallpaper was kept; add the wallpaper to complete this Scene.")
            } else if scene.packageID == nil {
                desktopWidgets.setSceneNotice(nil)
            }
            return
        }
        let displays = engine.topology.displays
        guard !displays.isEmpty else { return }
        let resolved = displays.compactMap { display -> (StudioDisplay, Wallpaper)? in
            guard let wallpaperID = scene.wallpaperAssignments[display.id],
                  let wallpaper = library.items.first(where: { $0.id == wallpaperID }),
                  FileManager.default.fileExists(atPath: library.file(for: wallpaper).path) else { return nil }
            return (display, wallpaper)
        }
        guard resolved.count == displays.count else {
            desktopWidgets.setSceneNotice("This Scene’s wallpaper isn’t available for every connected display. Current wallpapers were preserved.")
            return
        }
        if Set(resolved.map { $0.1.id }).count == 1, let wallpaper = resolved.first?.1 {
            engine.apply(wallpaper, from: library)
        } else {
            engine.setAssignmentMode(.independent)
            for (display, wallpaper) in resolved {
                engine.apply(wallpaper, to: display, from: library)
            }
        }
        desktopWidgets.setSceneNotice(engine.errorMessage)
    }

    private func prepareScenePackageExport() {
        guard let scene = desktopWidgets.activeScene else { return }
        let targets = engine.topology.displays.map {
            DesktopSceneDisplayTarget(id: $0.id, isPrimary: $0.isPrimary, isBuiltIn: $0.isBuiltIn)
        }
        let contentIDs = Dictionary(uniqueKeysWithValues: library.items.compactMap { wallpaper in
            wallpaper.sourceContentID.map { (wallpaper.id, $0) }
        })
        do {
            let package = try DesktopScenePackageExporter.makePackage(from: scene, displays: targets,
                                                                       wallpaperContentIDs: contentIDs)
            scenePackageToExport = DesktopScenePackageFile(package: package)
            isExportingScenePackage = true
        } catch DesktopScenePackageExportError.differentWallpapersPerDisplay {
            desktopWidgets.setSceneNotice("This Scene uses different wallpapers per display. The current package format supports one wallpaper content ID.")
        } catch DesktopScenePackageExportError.multipleDisplaysOfSameRole {
            desktopWidgets.setSceneNotice("This Scene uses multiple built-in or multiple external displays. The package display-role format cannot preserve those assignments yet.")
        } catch DesktopScenePackageExportError.incompleteWallpaperAssignments {
            desktopWidgets.setSceneNotice("This Scene has wallpaper assignments for only some connected displays. The package format cannot preserve a partial display assignment yet.")
        } catch DesktopScenePackageExportError.wallpaperUnavailable {
            desktopWidgets.setSceneNotice("A Scene wallpaper is not installed or has no stable content ID, so it cannot be exported as a portable package.")
        } catch DesktopScenePackageExportError.disconnectedWidgetDisplay {
            desktopWidgets.setSceneNotice("A widget is assigned to a disconnected display. Reconnect that display before exporting this Scene.")
        } catch {
            desktopWidgets.setSceneNotice("Studio couldn’t create a portable package for this Scene.")
        }
    }

    private func importScenePackage(from result: Result<[URL], Error>) {
        do {
            let url = try result.get().first ?? { throw CocoaError(.fileReadNoSuchFile) }()
            let didStartAccess = url.startAccessingSecurityScopedResource()
            defer { if didStartAccess { url.stopAccessingSecurityScopedResource() } }
            let package = try JSONDecoder().decode(DesktopScenePackage.self, from: Data(contentsOf: url)).validated()
            let wallpaper = library.items.first {
                $0.sourceContentID == package.wallpaperContentID &&
                FileManager.default.fileExists(atPath: library.file(for: $0).path)
            }
            let displays = engine.topology.displays.map {
                DesktopSceneDisplayTarget(id: $0.id, isPrimary: $0.isPrimary, isBuiltIn: $0.isBuiltIn)
            }
            guard desktopWidgets.install(package, on: displays, wallpaperID: wallpaper?.id) != nil else {
                desktopWidgets.setSceneNotice("Studio rejected this Scene package. Check its schema, layout values, and connected displays.")
                return
            }
        } catch {
            desktopWidgets.setSceneNotice("Scene import failed validation or could not be read: \(error.localizedDescription)")
        }
    }

    private var widgetPreview: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(Date.now, format: .dateTime.weekday(.wide).month(.abbreviated).day()).font(.caption.weight(.medium)).foregroundStyle(.white.opacity(0.78))
            Text(Date.now, format: .dateTime.hour().minute()).font(.system(size: 42, weight: .light, design: .rounded)).foregroundStyle(.white)
            Text("A calmer desktop").font(.caption).foregroundStyle(.white.opacity(0.72))
        }
        .padding(20).frame(width: 210, height: 170, alignment: .bottomLeading)
        .background(LinearGradient(colors: [Color(red: 0.32, green: 0.40, blue: 0.32), Color(red: 0.12, green: 0.16, blue: 0.13)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(.white.opacity(0.1)))
        .accessibilityLabel("Preview of the Studio Clock widget")
    }

    private var favoriteWidgetPreview: some View {
        ZStack(alignment: .bottomLeading) {
            RoundedRectangle(cornerRadius: 20).fill(LinearGradient(colors: [Color(red: 0.28, green: 0.34, blue: 0.28), Color(red: 0.12, green: 0.15, blue: 0.12)], startPoint: .topTrailing, endPoint: .bottomLeading))
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: library.items.first(where: \.isFavorite) == nil ? "heart" : "photo.fill").font(.system(size: 27, weight: .light)).foregroundStyle(.white.opacity(0.65))
                Text(library.items.first(where: \.isFavorite)?.name ?? "Choose a favourite in Studio").font(.caption.weight(.semibold)).foregroundStyle(.white).lineLimit(2)
                Text("Favourite Wallpaper").font(.caption2).foregroundStyle(.white.opacity(0.7))
            }.padding(15)
        }.frame(width: 190, height: 170)
    }

    private var countdownWidgetPreview: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("COUNTDOWN").font(.caption2.weight(.semibold)).tracking(1.2).foregroundStyle(.white.opacity(0.7))
            if let target = WidgetSharedData.countdownDate {
                Text("\(max(0, Calendar.current.dateComponents([.day], from: .now, to: target).day ?? 0))").font(.system(size: 42, weight: .light, design: .rounded)).foregroundStyle(.white)
                Text("days until your date").font(.caption).foregroundStyle(.white.opacity(0.8))
            } else {
                Text("Set a date in Settings").font(.headline).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }.padding(17).frame(width: 190, height: 170, alignment: .topLeading)
            .background(LinearGradient(colors: [Color(red: 0.39, green: 0.30, blue: 0.23), Color(red: 0.17, green: 0.16, blue: 0.14)], startPoint: .topLeading, endPoint: .bottomTrailing), in: RoundedRectangle(cornerRadius: 20))
    }

    private func widgetGalleryCard<Content: View>(_ title: String, sizes: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            content()
            Text(title).font(.headline)
            Text(sizes).font(.caption).foregroundStyle(.secondary)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func wallpaperSection(_ title: String, subtitle: String, items: [Wallpaper]) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 5) { Text(title).font(.title2.weight(.semibold)); Text(subtitle).foregroundStyle(.secondary) }
                Spacer()
                if !items.isEmpty { Button("See all") { section = .library }.buttonStyle(.plain).foregroundStyle(.tint) }
            }
            if items.isEmpty {
                Text("Favourites you add will appear here.").font(.callout).foregroundStyle(.secondary).padding(.vertical, 16)
            } else { wallpaperGrid(items) }
        }
    }

    private func wallpaperGrid(_ items: [Wallpaper]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 220, maximum: 340), spacing: 18)], alignment: .leading, spacing: 24) {
            ForEach(items) { item in
                WallpaperCard(item: item, posterURL: library.poster(for: item), isActive: item.id == library.activeID || library.displayAssignments.values.contains(where: { $0.wallpaperID == item.id })) {
                    selectedWallpaper = item
                } apply: { engine.apply(item, from: library) } toggleFavorite: {
                    withAnimation(.snappy(duration: 0.18)) { library.toggleFavorite(item.id) }
                }
            }
        }
    }

    private func pageHeading(_ title: String, subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 34, weight: .medium, design: .serif))
            Text(subtitle).font(.title3).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func heroArtwork(_ item: Wallpaper) -> some View {
        if let url = library.poster(for: item), let image = PosterImageCache.image(for: url) {
            Image(nsImage: image).resizable().scaledToFill()
        } else {
            Rectangle().fill(Color(nsColor: .underPageBackgroundColor)).overlay(Image(systemName: "photo").font(.system(size: 44)).foregroundStyle(.tertiary))
        }
    }
}

@MainActor
private func availableStudioCategories(library: Library) -> [String] {
    let catalogueCategories = StudioWallpaperCategoryCache.values
    return Set((catalogueCategories + library.items.map(\.category)).filter { $0 != "All" }).sorted()
}

private enum StudioWallpaperCategoryCache {
    static let values = LiveWallpaperCatalogueDocument.load()?.items.map(\.category) ?? []
}

private func categorySymbol(_ value: String) -> String {
    switch value {
    case "Nature": "leaf"
    case "Space": "moon.stars"
    case "Abstract": "circle.hexagongrid"
    case "Anime & Illustration": "paintbrush.pointed"
    case "Cyberpunk & City": "building.2"
    case "Architecture": "building.columns"
    case "Minimal": "circle"
    default: "cloud"
    }
}

private struct WallpaperDetailView: View {
    let item: Wallpaper
    @ObservedObject var library: Library
    @ObservedObject var engine: DesktopEngine
    @Environment(\.dismiss) private var dismiss
    @State private var category: String

    init(item: Wallpaper, library: Library, engine: DesktopEngine) {
        self.item = item
        self.library = library
        self.engine = engine
        _category = State(initialValue: item.category)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Group {
                if let url = library.poster(for: item), let image = PosterImageCache.image(for: url) { Image(nsImage: image).resizable().scaledToFit() }
                else { ContentUnavailableView("Preview unavailable", systemImage: "photo") }
            }.frame(maxWidth: .infinity, maxHeight: 480).background(.black.opacity(0.15))
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(item.name).font(.system(size: 27, weight: .medium, design: .serif))
                    Text("\(item.category)  ·  \(item.kind)  ·  \(item.width) × \(item.height)").foregroundStyle(.secondary)
                    if let duration = item.duration { Text("\(Int(duration)) seconds").font(.caption).foregroundStyle(.secondary) }
                    if let fileSize = item.fileSize {
                        let formatter = ByteCountFormatter()
                        Text("\(formatter.string(fromByteCount: fileSize)) · \(Double(item.width) / Double(max(item.height, 1)), specifier: "%.2f"):1 aspect ratio").font(.caption).foregroundStyle(.secondary)
                    }
                    if let creator = item.creatorName { Text("By \(creator)").font(.callout).foregroundStyle(.secondary) }
                    if let source = item.sourceName { Text("Source: \(source)").font(.callout).foregroundStyle(.secondary) }
                    if let license = item.licenseName { Text("Licence: \(license)").font(.callout).foregroundStyle(.secondary) }
                    if let attribution = item.attribution { Text(attribution).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                    if let sourceURL = item.sourcePageURL {
                        Button("Open Original Source") { NSWorkspace.shared.open(sourceURL) }.buttonStyle(.link)
                    }
                    Picker("Category", selection: $category) {
                        Text("Uncategorised").tag("All")
                        ForEach(availableStudioCategories(library: library), id: \.self) { Text($0).tag($0) }
                    }.frame(maxWidth: 260).onChange(of: category) { _, value in library.setCategory(value, for: item.id) }
                }
                Spacer()
                Button { library.toggleFavorite(item.id) } label: { Image(systemName: item.isFavorite ? "heart.fill" : "heart") }.help(item.isFavorite ? "Remove from favourites" : "Add to favourites")
            }
            HStack {
                Button { engine.apply(item, from: library); dismiss() } label: { Label("Apply to Desktop", systemImage: "desktopcomputer") }.buttonStyle(.borderedProminent)
                Button("Done") { dismiss() }.buttonStyle(.bordered)
            }
        }.padding(22).frame(minWidth: 620, minHeight: 560)
    }
}

private struct CollectionEditorContext: Identifiable {
    let id = UUID()
    let collection: WallpaperCollection?
}

private struct CollectionNameEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    let save: (String) -> Void

    init(initialName: String, save: @escaping (String) -> Void) {
        _name = State(initialValue: initialName)
        self.save = save
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text(name.isEmpty ? "New Collection" : "Collection Name").font(.title2.weight(.semibold))
            TextField("Name", text: $name).textFieldStyle(.roundedBorder).onSubmit(commit)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { commit() }.keyboardShortcut(.defaultAction).disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(24).frame(width: 380)
    }

    private func commit() {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanName.isEmpty else { return }
        save(cleanName)
        dismiss()
    }
}

private struct CollectionWallpaperRow: View {
    let item: Wallpaper
    let posterURL: URL?
    let canMoveUp: Bool
    let canMoveDown: Bool
    let open: () -> Void
    let apply: () -> Void
    let moveUp: () -> Void
    let moveDown: () -> Void
    let remove: () -> Void

    var body: some View {
        HStack(spacing: 13) {
            Button(action: open) {
                HStack(spacing: 13) {
                    if let posterURL, let image = PosterImageCache.image(for: posterURL) {
                        Image(nsImage: image).resizable().scaledToFill().frame(width: 104, height: 60).clipped().clipShape(RoundedRectangle(cornerRadius: 7))
                    } else { RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .controlBackgroundColor)).frame(width: 104, height: 60) }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.name).font(.headline).lineLimit(1)
                        Text("\(item.kind) · \(item.width) × \(item.height)").font(.caption).foregroundStyle(.secondary)
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            Spacer()
            Button("Apply", action: apply).buttonStyle(.bordered).controlSize(.small)
            Button(action: moveUp) { Image(systemName: "chevron.up") }.buttonStyle(.borderless).disabled(!canMoveUp).help("Move up")
            Button(action: moveDown) { Image(systemName: "chevron.down") }.buttonStyle(.borderless).disabled(!canMoveDown).help("Move down")
            Button(role: .destructive, action: remove) { Image(systemName: "minus.circle") }.buttonStyle(.borderless).help("Remove from collection")
        }
        .padding(10)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.55), in: RoundedRectangle(cornerRadius: 10))
    }
}

@MainActor
enum PosterImageCache {
    static let countLimit = 32
    static let estimatedCostLimit = 64 * 1_024 * 1_024
    static let menuThumbnailCountLimit = 64
    static let menuThumbnailCostLimit = 16 * 1_024 * 1_024

    private static let cache: NSCache<NSURL, NSImage> = {
        let cache = NSCache<NSURL, NSImage>()
        cache.countLimit = countLimit
        cache.totalCostLimit = estimatedCostLimit
        return cache
    }()

    private static let menuThumbnailCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = menuThumbnailCountLimit
        cache.totalCostLimit = menuThumbnailCostLimit
        return cache
    }()

    static func image(for url: URL) -> NSImage? {
        let key = url as NSURL
        if let cached = cache.object(forKey: key) { return cached }
        guard let image = NSImage(contentsOf: url) else { return nil }
        let fileSize = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?.int64Value ?? 0
        let pixelSizes = image.representations.map { ($0.pixelsWide, $0.pixelsHigh) }
        cache.setObject(image, forKey: key,
                        cost: estimatedMemoryCost(pixelSizes: pixelSizes, fallbackFileSize: fileSize))
        return image
    }

    static func menuThumbnail(for url: URL, maxPixelSize: Int = 256) -> NSImage? {
        guard maxPixelSize > 0 else { return nil }
        let key = "\(url.standardizedFileURL.path)#\(maxPixelSize)" as NSString
        if let cached = menuThumbnailCache.object(forKey: key) { return cached }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0 else { return nil }
        let properties = CGImageSourceCopyProperties(source, nil) as? [CFString: Any] ?? [:]
        let index = ImageSourcePrimaryIndex.resolve(imageCount: CGImageSourceGetCount(source), properties: properties)
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, index, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
            kCGImageSourceCreateThumbnailWithTransform: true
        ] as CFDictionary) else { return nil }
        let image = NSImage(cgImage: cgImage, size: .zero)
        let cost = estimatedMemoryCost(pixelSizes: [(cgImage.width, cgImage.height)], fallbackFileSize: 1)
        menuThumbnailCache.setObject(image, forKey: key, cost: cost)
        return image
    }

    static func estimatedMemoryCost(pixelSizes: [(Int, Int)], fallbackFileSize: Int64) -> Int {
        var total = 0
        for (rawWidth, rawHeight) in pixelSizes {
            guard rawWidth > 0, rawHeight > 0 else { continue }
            let width = min(rawWidth, estimatedCostLimit)
            let height = min(rawHeight, estimatedCostLimit)
            let (pixels, pixelOverflow) = width.multipliedReportingOverflow(by: height)
            let (bytes, byteOverflow) = pixels.multipliedReportingOverflow(by: 4)
            if pixelOverflow || byteOverflow { return estimatedCostLimit }
            let (sum, sumOverflow) = total.addingReportingOverflow(bytes)
            if sumOverflow || sum >= estimatedCostLimit { return estimatedCostLimit }
            total = sum
        }
        if total > 0 { return max(total, 1) }
        return Int(min(max(fallbackFileSize, 1), Int64(estimatedCostLimit)))
    }
}
