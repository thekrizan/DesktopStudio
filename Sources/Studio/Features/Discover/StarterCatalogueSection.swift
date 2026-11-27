import SwiftUI
import AppKit

struct StarterCatalogueSection: View {
    @ObservedObject var library: Library
    let selectedCategory: String
    @State private var activeDownloads: [String: Task<Void, Never>] = [:]
    @State private var statusByID: [String: String] = [:]
    private let catalogue = StarterCatalogue.load()

    private var visibleItems: [StarterWallpaper] {
        guard let items = catalogue?.items else { return [] }
        return selectedCategory == "All" ? items : items.filter { $0.category == selectedCategory }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Starter collection").font(.title2.weight(.semibold))
                    Text("15 still wallpapers from Wikimedia Commons. Add each one when you choose.").foregroundStyle(.secondary)
                }
                Spacer()
                Text("CC0 · CC BY · Public domain").font(.caption).foregroundStyle(.secondary)
            }
            if let catalogue {
                Text(catalogue.sourcePolicy).font(.caption).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 225), spacing: 18)], alignment: .leading, spacing: 22) {
                    ForEach(visibleItems) { item in catalogueCard(item) }
                }
            } else {
                ContentUnavailableView("Catalogue unavailable", systemImage: "books.vertical", description: Text("Studio couldn’t read the bundled wallpaper catalogue."))
            }
        }
    }

    private func catalogueCard(_ item: StarterWallpaper) -> some View {
        let installed = library.items.contains(where: { $0.sourcePageURL == item.sourcePageURL })
        return VStack(alignment: .leading, spacing: 9) {
            AsyncImage(url: item.posterURL) { phase in
                switch phase {
                case .success(let image): image.resizable().scaledToFill()
                case .failure: Rectangle().fill(Color(nsColor: .controlBackgroundColor)).overlay(Image(systemName: "photo").foregroundStyle(.secondary))
                default: Rectangle().fill(Color(nsColor: .controlBackgroundColor)).overlay(ProgressView())
                }
            }
            .frame(height: 166).frame(maxWidth: .infinity).clipped().clipShape(RoundedRectangle(cornerRadius: 10))
            HStack {
                Text(item.title).font(.headline).lineLimit(1)
                Spacer(minLength: 4)
                Text("\(item.resolution.width) × \(item.resolution.height)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
            Text("\(item.category) · \(item.creator)").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            HStack {
                Text(item.licenseName).font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                Spacer()
                Button { NSWorkspace.shared.open(item.sourcePageURL) } label: { Image(systemName: "arrow.up.right.square") }.buttonStyle(.plain).help("Open source and licence details")
            }
            HStack {
                if let task = activeDownloads[item.id], !task.isCancelled {
                    ProgressView().controlSize(.small)
                    Text(statusByID[item.id] ?? "Adding…").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("Cancel") { task.cancel() }.buttonStyle(.borderless)
                } else if installed {
                    Label("In My Library", systemImage: "checkmark.circle.fill").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                } else {
                    Button { startDownload(item) } label: { Label("Add to Library", systemImage: "arrow.down.to.line") }
                        .buttonStyle(.bordered).controlSize(.small)
                    Spacer()
                    Text(item.sizeLabel).font(.caption2).foregroundStyle(.tertiary)
                }
            }.padding(.top, 2)
            if let status = statusByID[item.id], activeDownloads[item.id] == nil {
                Text(status).font(.caption2).foregroundStyle(.orange).lineLimit(2)
            }
        }
        .padding(.bottom, 5)
    }

    private func startDownload(_ item: StarterWallpaper) {
        guard activeDownloads[item.id] == nil else { return }
        statusByID[item.id] = nil
        let task = Task { @MainActor in
            defer { activeDownloads[item.id] = nil }
            var temporaryFile: URL?
            do {
                statusByID[item.id] = "Downloading and checking…"
                let file = try await CatalogueDownloader.download(item)
                temporaryFile = file
                try Task.checkCancellation()
                statusByID[item.id] = "Validating image…"
                try await library.importFile(file, name: item.title, category: item.category, attribution: item.attributionRecord)
                statusByID[item.id] = nil
            } catch is CancellationError {
                statusByID[item.id] = "Download cancelled"
            } catch {
                statusByID[item.id] = error.localizedDescription
            }
            if let temporaryFile { try? FileManager.default.removeItem(at: temporaryFile) }
        }
        activeDownloads[item.id] = task
    }
}
