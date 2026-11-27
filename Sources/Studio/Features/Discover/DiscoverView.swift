import SwiftUI
import AppKit

enum StudioSection: String, Hashable, CaseIterable, Identifiable {
    case discover = "Discover"
    case library = "My Library"
    case collections = "Collections"
    case widgets = "Widgets"
    case community = "Community"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .discover: "sparkles"
        case .library: "square.grid.2x2"
        case .collections: "rectangle.stack"
        case .widgets: "widget.small"
        case .community: "globe"
        }
    }
}

private let studioCategories = ["Nature", "Space", "Abstract", "Anime & Illustration", "Cyberpunk & City", "Architecture", "Minimal", "Atmospheric"]

struct DiscoverView: View {
    @ObservedObject var library: Library
    @ObservedObject var engine: DesktopEngine
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("studio.appearance") private var appearance = "System"
    @AppStorage("studio.accent") private var accent = "Sage"
    @State private var section: StudioSection = .discover
    @State private var searchText = ""
    @State private var category = "All"
    @State private var mediaFilter = "All"
    @State private var favoritesOnly = false
    @State private var sortMode = "Recently added"
    @State private var selectedWallpaper: Wallpaper?
    @State private var selectedCollectionID: UUID?
    @State private var collectionEditor: CollectionEditorContext?
    @State private var collectionToDelete: WallpaperCollection?

    private var studioAccent: Color {
        accent == "Copper" ? Color(red: 0.71, green: 0.54, blue: 0.40) : Color(red: 0.63, green: 0.67, blue: 0.55)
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
                ToolbarItem { Button { ImportCoordinator.present(library: library) } label: { Image(systemName: "plus") }.help("Import wallpaper") }
            }
        } detail: {
            Group {
                switch section {
                case .discover: discoverScreen
                case .library: libraryScreen
                case .collections: collectionsScreen
                case .widgets: widgetsScreen
                case .community: CommunityView(query: $searchText)
                }
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .preferredColorScheme(appearance == "System" ? nil : appearance == "Dark" ? .dark : .light)
        .tint(studioAccent)
        .searchable(text: $searchText, placement: .toolbar, prompt: section == .community ? "Search Wallhaven" : "Search wallpapers")
        .onChange(of: section) { _, _ in searchText = "" }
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
    }

    private var discoverScreen: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 34) {
                if let featured = library.items.first(where: { $0.id == library.activeID }) ?? library.items.first {
                    featuredHero(featured)
                } else {
                    welcomeHero
                }
                categoryBrowser
                StarterCatalogueSection(library: library, selectedCategory: category)
                if !library.items.isEmpty {
                    wallpaperSection("Recently added", subtitle: "From your Studio library", items: Array(library.items.prefix(8)))
                    wallpaperSection("Your favourites", subtitle: "A little closer to home", items: Array(library.items.filter(\.isFavorite).prefix(8)))
                }
                HStack {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("Beyond your library").font(.title2.weight(.semibold))
                        Text("Browse community wallpapers with their original source and creator details.").foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Explore Community") { section = .community }.buttonStyle(.bordered)
                }
                .padding(.top, 4)
            }
            .padding(32)
            .frame(maxWidth: 1500, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .center)
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: category)
    }

    private var welcomeHero: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 22).fill(LinearGradient(colors: [Color(red: 0.23, green: 0.27, blue: 0.22), Color(red: 0.11, green: 0.13, blue: 0.11)], startPoint: .topTrailing, endPoint: .bottomLeading))
            HStack {
                VStack(alignment: .leading, spacing: 15) {
                    Text("A DESKTOP, REIMAGINED").font(.caption.weight(.semibold)).tracking(1.7).foregroundStyle(Color(red: 0.72, green: 0.76, blue: 0.64))
                    Text("Find your\natmosphere.").font(.system(size: 43, weight: .medium, design: .serif)).lineSpacing(-2)
                    Text("A considered home for moving images, still art, and the details that make your Mac yours.").font(.title3).foregroundStyle(.secondary).frame(maxWidth: 470, alignment: .leading)
                    HStack(spacing: 12) {
                        Button { ImportCoordinator.present(library: library) } label: { Label("Import artwork", systemImage: "plus") }.buttonStyle(.borderedProminent).tint(studioAccent)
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
                pageHeading("My Library", subtitle: "Your wallpapers, organized and ready for the desktop.")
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
                    Button { ImportCoordinator.present(library: library) } label: { Label("Import Wallpapers…", systemImage: "plus") }.buttonStyle(.borderedProminent)
                } else {
                    wallpaperGrid(localItems)
                }
            }.padding(32).frame(maxWidth: 1500, alignment: .leading).frame(maxWidth: .infinity)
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
                pageHeading("Widgets", subtitle: "Small, glanceable details for a desktop that feels like yours.")
                Text("A little more atmosphere").font(.system(size: 28, weight: .medium, design: .serif))
                Text("Add Studio widgets from Edit Widgets on your desktop. macOS controls where they appear and how often they refresh.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                HStack(alignment: .top, spacing: 18) {
                    widgetGalleryCard("Clock & Date", sizes: "Small · Medium · Large") { widgetPreview }
                    widgetGalleryCard("Favourite Wallpaper", sizes: "Small · Medium · Large") { favoriteWidgetPreview }
                    widgetGalleryCard("Countdown", sizes: "Small · Medium · Large") { countdownWidgetPreview }
                }
                Label("Your favourite image and countdown date are shared with the widget extension through Studio’s private App Group.", systemImage: "lock.shield")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.padding(32).frame(maxWidth: 1200, alignment: .leading).frame(maxWidth: .infinity)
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
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 18)], alignment: .leading, spacing: 22) {
            ForEach(items) { item in
                WallpaperCard(item: item, posterURL: library.poster(for: item), isActive: item.id == library.activeID) {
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
                        ForEach(studioCategories, id: \.self) { Text($0).tag($0) }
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
    private static let cache = NSCache<NSURL, NSImage>()
    static func image(for url: URL) -> NSImage? {
        let key = url as NSURL
        if let cached = cache.object(forKey: key) { return cached }
        guard let image = NSImage(contentsOf: url) else { return nil }
        cache.setObject(image, forKey: key)
        return image
    }
}
