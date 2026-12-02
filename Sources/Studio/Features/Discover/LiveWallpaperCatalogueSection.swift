import AppKit
import SwiftUI

struct LiveWallpaperCatalogueSection: View {
    @ObservedObject var library: Library
    @ObservedObject var engine: DesktopEngine
    let selectedCategory: String
    @State private var tasks: [String: Task<Void, Never>] = [:]
    @State private var progressByID: [String: Double] = [:]
    @State private var statusByID: [String: String] = [:]
    @State private var collectionTask: Task<Void, Never>?
    @State private var collectionProgress = 0
    @State private var collectionTotal = 0
    @State private var collectionEntryID: String?
    @State private var collectionError: String?
    @State private var catalogue = LiveWallpaperCatalogueDocument.load()

    private var entries: [LiveWallpaperEntry] {
        let items = catalogue?.items ?? []
        return selectedCategory == "All" ? items : items.filter { $0.category == selectedCategory }
    }

    private var estimatedTotal: Int64 { catalogue?.items.reduce(0) { $0 + $1.estimatedFileSize } ?? 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Live wallpaper collection").font(.title2.weight(.semibold))
                    Text("Official NASA and NOAA video sources. Studio checks each download’s metadata and integrity before adding it to your library; playback support is verified when the video is applied.").foregroundStyle(.secondary)
                }
                Spacer()
                if let catalogue {
                    Button(collectionTask == nil ? "Install Collection · \(ByteCountFormatter.string(fromByteCount: estimatedTotal, countStyle: .file))" : "Cancel Install") {
                        if let collectionTask { collectionTask.cancel() }
                        else { installCollection(catalogue.items) }
                    }.buttonStyle(.borderedProminent).controlSize(.small)
                }
            }
            if let catalogue {
                Text(catalogue.sourcePolicy).font(.caption).foregroundStyle(.tertiary).fixedSize(horizontal: false, vertical: true)
                if collectionTask != nil {
                    HStack(spacing: 10) {
                        ProgressView(value: Double(collectionProgress), total: Double(catalogue.items.count)).frame(maxWidth: 220)
                        Text("Installing source \(min(collectionProgress + 1, max(collectionTotal, 1))) of \(collectionTotal)…").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if let collectionError { Label(collectionError, systemImage: "exclamationmark.triangle").font(.caption).foregroundStyle(.orange) }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 18)], alignment: .leading, spacing: 22) {
                    ForEach(entries) { entry in card(entry) }
                }
            } else {
                HStack(spacing: 12) {
                    Image(systemName: "video.slash").font(.title3).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Live collection unavailable").font(.subheadline.weight(.semibold))
                        Text("The source catalogue could not be loaded. Your local library is still available.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button("Retry") { catalogue = LiveWallpaperCatalogueDocument.load() }
                        .buttonStyle(.bordered).controlSize(.small)
                }
                .padding(13)
                .background(Color(nsColor: .controlBackgroundColor).opacity(0.48), in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    private func card(_ entry: LiveWallpaperEntry) -> some View {
        let installed = library.items.first { $0.kind == "Video" && $0.sourcePageURL == entry.sourcePageURL }
        return VStack(alignment: .leading, spacing: 9) {
            ZStack(alignment: .bottomLeading) {
                if let posterURL = entry.posterURL {
                    AsyncImage(url: posterURL) { phase in
                        switch phase {
                        case .success(let image): image.resizable().scaledToFill()
                        case .failure: posterPlaceholder
                        default: posterPlaceholder.overlay(ProgressView())
                        }
                    }.frame(height: 156).frame(maxWidth: .infinity).clipped()
                } else { posterPlaceholder.frame(height: 156) }
                LinearGradient(colors: [.clear, .black.opacity(0.56)], startPoint: .center, endPoint: .bottom)
                Label("VIDEO SOURCE", systemImage: "play.rectangle.fill").font(.caption2.weight(.semibold)).tracking(0.7).foregroundStyle(.white).padding(11)
            }
            .frame(height: 156).clipShape(RoundedRectangle(cornerRadius: 10))

            HStack(alignment: .firstTextBaseline) {
                Text(entry.title).font(.headline).lineLimit(1)
                Spacer(minLength: 4)
                Text("\(entry.resolution.width) × \(entry.resolution.height)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
            }
            Text("\(entry.category) · \(entry.creator)").font(.caption).foregroundStyle(.secondary).lineLimit(2)
            Text(entry.description).font(.caption).foregroundStyle(.secondary).lineLimit(2).frame(minHeight: 32, alignment: .topLeading)
            HStack {
                Text("Est. \(entry.estimatedSizeLabel)").font(.caption2).foregroundStyle(.tertiary)
                Spacer()
                Button("Source & rights") { NSWorkspace.shared.open(entry.sourcePageURL) }.buttonStyle(.plain).font(.caption)
            }
            if let installed {
                HStack {
                    Label(installed.id == library.activeID ? "Assigned" : "In Library", systemImage: "checkmark.circle.fill").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    Spacer()
                    Button("Apply") { engine.apply(installed, from: library) }.buttonStyle(.borderedProminent).controlSize(.small)
                }
            } else if let task = tasks[entry.id] {
                HStack(spacing: 8) {
                    ProgressView(value: progressByID[entry.id] ?? 0).frame(maxWidth: .infinity)
                    Button("Cancel") { task.cancel() }.buttonStyle(.borderless)
                }
                Text(statusByID[entry.id] ?? "Downloading and validating…").font(.caption2).foregroundStyle(.secondary)
            } else if collectionEntryID == entry.id {
                ProgressView(value: progressByID[entry.id] ?? 0)
                Text(statusByID[entry.id] ?? "Installing…").font(.caption2).foregroundStyle(.secondary)
            } else {
                HStack {
                    Button { download(entry) } label: { Label("Download & Validate", systemImage: "arrow.down.to.line") }
                        .buttonStyle(.bordered).controlSize(.small)
                    Spacer()
                    Text("Source-listed · not yet installed").font(.caption2).foregroundStyle(.tertiary)
                }
            }
            if let message = statusByID[entry.id], tasks[entry.id] == nil {
                Text(message).font(.caption2).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.bottom, 4)
        .accessibilityElement(children: .contain)
    }

    private var posterPlaceholder: some View {
        Rectangle().fill(Color(nsColor: .controlBackgroundColor)).overlay {
            Image(systemName: "sparkles.tv").font(.system(size: 34, weight: .light)).foregroundStyle(.secondary)
        }
    }

    private func download(_ entry: LiveWallpaperEntry) {
        guard tasks[entry.id] == nil else { return }
        statusByID[entry.id] = nil
        let task = Task { @MainActor in
            defer { tasks[entry.id] = nil }
            do { try await install(entry) }
            catch is CancellationError { statusByID[entry.id] = "Download cancelled. No partial library item was created." }
            catch { statusByID[entry.id] = error.localizedDescription }
        }
        tasks[entry.id] = task
    }

    private func installCollection(_ entries: [LiveWallpaperEntry]) {
        guard collectionTask == nil else { return }
        collectionError = nil
        collectionProgress = 0
        let pending = entries.filter { entry in !library.items.contains(where: { $0.kind == "Video" && $0.sourcePageURL == entry.sourcePageURL }) }
        collectionTotal = pending.count
        let task = Task { @MainActor in
            defer {
                if Task.isCancelled, let collectionEntryID {
                    statusByID[collectionEntryID] = "Collection install cancelled. Completed downloads remain in your library."
                }
                collectionTask = nil
                collectionEntryID = nil
            }
            for entry in pending {
                if Task.isCancelled { return }
                collectionEntryID = entry.id
                do { try await install(entry); collectionProgress += 1 }
                catch is CancellationError { return }
                catch { collectionError = "\(entry.title): \(error.localizedDescription)"; return }
            }
        }
        collectionTask = task
    }

    private func install(_ entry: LiveWallpaperEntry) async throws {
        statusByID[entry.id] = "Downloading…"
        progressByID[entry.id] = 0
        var temporary: URL?
        defer {
            if let temporary { try? FileManager.default.removeItem(at: temporary) }
            progressByID[entry.id] = nil
        }
        temporary = try await LiveWallpaperDownloader.download(entry) { value in
            Task { @MainActor in
                progressByID[entry.id] = value
                statusByID[entry.id] = "Downloading · \(Int(value * 100))%"
            }
        }
        try Task.checkCancellation()
        guard let temporary else { throw LiveWallpaperDownloadError.invalidResponse }
        statusByID[entry.id] = "Inspecting video, hashing, and generating poster…"
        try await library.importFile(temporary, name: entry.title, category: entry.category, attribution: entry.attributionRecord)
        statusByID[entry.id] = nil
    }
}
