import SwiftUI
import AppKit

struct CommunityView: View {
    @Binding var query: String
    @State private var category: WallhavenCategory = .general
    @State private var results: [CommunityWallpaper] = []
    @State private var currentPage = 1
    @State private var lastPage = 1
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var selected: CommunityWallpaper?
    private let provider = WallhavenProvider()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Community").font(.system(size: 34, weight: .medium, design: .serif))
                    Text("Discover art across the web. Every result links back to its original creator page.").font(.title3).foregroundStyle(.secondary)
                }
                HStack(spacing: 10) {
                    Picker("Category", selection: $category) {
                        ForEach(WallhavenCategory.allCases) { value in Text(value.rawValue).tag(value) }
                    }.pickerStyle(.segmented).frame(maxWidth: 340)
                    Spacer()
                    Text("SFW results only").font(.caption).foregroundStyle(.secondary)
                }
                if let errorMessage {
                    ContentUnavailableView {
                        Label("Couldn’t load community results", systemImage: "wifi.exclamationmark")
                    } description: { Text(errorMessage) } actions: {
                        Button("Try Again") { Task { await load(page: 1, replacing: true) } }
                    }
                } else if results.isEmpty && !isLoading {
                    ContentUnavailableView.search(text: query)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 18)], spacing: 22) {
                        ForEach(results) { item in
                            CommunityCard(item: item) { selected = item }
                        }
                    }
                }
                if isLoading { ProgressView("Searching Wallhaven…").frame(maxWidth: .infinity).padding(.vertical, 12) }
                if currentPage < lastPage && !results.isEmpty {
                    Button("Load more") { Task { await load(page: currentPage + 1, replacing: false) } }
                        .buttonStyle(.bordered).frame(maxWidth: .infinity)
                }
                Divider().padding(.top, 8)
                VStack(alignment: .leading, spacing: 12) {
                    Text("Find more inspiration").font(.title3.weight(.semibold))
                    Text("These links open community searches in your browser. Studio does not scrape or rehost their media.").font(.callout).foregroundStyle(.secondary)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 10)], alignment: .leading, spacing: 10) {
                        communityLink("Live wallpaper recommendations", subreddit: "wallpapers", terms: "live wallpaper recommendations")
                        communityLink("Nature live wallpapers", subreddit: "wallpapers", terms: "nature live wallpaper")
                        communityLink("Anime wallpaper discovery", subreddit: "Animewallpaper", terms: "wallpaper")
                        communityLink("Abstract & shader art", subreddit: "wallpapers", terms: "abstract shader wallpaper")
                        communityLink("macOS personalisation", subreddit: "mac", terms: "desktop customisation wallpaper")
                        communityLink("Wallpaper Engine collections", subreddit: "wallpaperengine", terms: "collections")
                    }
                }.padding(.bottom, 28)
            }
            .padding(32).frame(maxWidth: 1500, alignment: .leading).frame(maxWidth: .infinity)
        }
        .task(id: "\(category.rawValue):\(query.trimmingCharacters(in: .whitespacesAndNewlines))") {
            await load(page: 1, replacing: true)
        }
        .sheet(item: $selected) { item in CommunityDetailView(item: item) }
    }

    private func load(page: Int, replacing: Bool) async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let pageResult = try await provider.search(query: query, category: category, page: page)
            guard !Task.isCancelled else { return }
            if replacing { results = pageResult.data } else { results.append(contentsOf: pageResult.data) }
            currentPage = pageResult.meta.currentPage
            lastPage = pageResult.meta.lastPage
        } catch is CancellationError {
            return
        } catch {
            if !Task.isCancelled { errorMessage = error.localizedDescription }
        }
    }

    private func communityLink(_ title: String, subreddit: String, terms: String) -> some View {
        let url = URL(string: "https://www.reddit.com/r/\(subreddit)/search/?q=\(terms.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "wallpaper")&restrict_sr=1")
        return Button {
            if let url { NSWorkspace.shared.open(url) }
        } label: {
            HStack {
                Image(systemName: "arrow.up.right.square").foregroundStyle(.secondary)
                Text(title).lineLimit(1)
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.right").font(.caption).foregroundStyle(.tertiary)
            }.padding(13).background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(.plain).help("Open Reddit search in your browser")
    }
}

private struct CommunityCard: View {
    let item: CommunityWallpaper
    let select: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: select) {
            VStack(alignment: .leading, spacing: 9) {
                AsyncImage(url: item.thumbs.large) { phase in
                    switch phase {
                    case .success(let image): image.resizable().scaledToFill()
                    case .failure: Rectangle().fill(Color(nsColor: .controlBackgroundColor)).overlay(Image(systemName: "photo").foregroundStyle(.secondary))
                    default: Rectangle().fill(Color(nsColor: .controlBackgroundColor)).overlay(ProgressView())
                    }
                }
                .frame(height: 172).frame(maxWidth: .infinity).clipped().clipShape(RoundedRectangle(cornerRadius: 11))
                HStack {
                    Text(item.category.capitalized).font(.subheadline.weight(.medium))
                    Spacer()
                    Text(item.resolution).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                HStack {
                    Text("Wallhaven · \(item.ratio)").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: "arrow.up.right.square").font(.caption).foregroundStyle(.secondary)
                }
            }
            .contentShape(Rectangle())
            .scaleEffect(hovering ? 1.01 : 1)
            .animation(.easeOut(duration: 0.15), value: hovering)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("Community wallpaper, \(item.resolution), opens source details")
    }
}

private struct CommunityDetailView: View {
    let item: CommunityWallpaper
    @State private var details: WallhavenWallpaperDetails?
    @State private var detailIssue: String?
    private let provider = WallhavenProvider()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            AsyncImage(url: item.thumbs.original) { phase in
                if let image = phase.image { image.resizable().scaledToFit() }
                else if phase.error != nil { ContentUnavailableView("Preview unavailable", systemImage: "photo") }
                else { ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity) }
            }.frame(maxWidth: .infinity, maxHeight: 520).background(.black.opacity(0.16))
            Text("Wallhaven · \(item.category.capitalized)").font(.system(size: 26, weight: .medium, design: .serif))
            Text("\(item.resolution)  ·  Aspect ratio \(item.ratio)  ·  SFW").foregroundStyle(.secondary)
            if let details {
                if let creator = details.data.uploader?.username { Text("Uploaded by \(creator)").font(.callout).foregroundStyle(.secondary) }
                if let source = details.data.source, !source.isEmpty { Text("Original source: \(source)").font(.callout).foregroundStyle(.secondary).lineLimit(2) }
                if let tags = details.data.tags, !tags.isEmpty { Text(tags.prefix(8).map(\.name).joined(separator: " · ")).font(.caption).foregroundStyle(.tertiary).lineLimit(2) }
            } else if let detailIssue {
                Text(detailIssue).font(.caption).foregroundStyle(.secondary)
            } else {
                ProgressView("Loading source details…").controlSize(.small)
            }
            Label("This is an external community result. Wallhaven’s listing does not grant Studio redistribution rights. Open the source page to review creator and usage information.", systemImage: "info.circle")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Open Source Page") { NSWorkspace.shared.open(item.url) }.buttonStyle(.borderedProminent)
                Button("Open Original Image") { NSWorkspace.shared.open(item.path) }.buttonStyle(.bordered)
                Spacer()
            }
        }
        .padding(22).frame(minWidth: 660, minHeight: 600)
        .task(id: item.id) {
            do { details = try await provider.details(for: item.id) }
            catch { detailIssue = "Uploader details are unavailable; use the source page for current information." }
        }
    }
}
