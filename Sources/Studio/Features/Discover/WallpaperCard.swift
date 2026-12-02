import SwiftUI
import AppKit

struct WallpaperCard: View {
    let item: Wallpaper
    let posterURL: URL?
    let isActive: Bool
    let select: () -> Void
    let apply: () -> Void
    let toggleFavorite: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ZStack {
                Color.black.opacity(0.16)
                GeometryReader { proxy in
                    Group {
                        if let posterURL, let image = PosterImageCache.image(for: posterURL) {
                            Image(nsImage: image).resizable().scaledToFill()
                        } else {
                            Rectangle().fill(Color.white.opacity(0.06)).overlay(Image(systemName: "photo").foregroundStyle(.secondary))
                        }
                    }
                    .frame(width: proxy.size.width, height: proxy.size.height)
                    .clipped()
                }
                .aspectRatio(16 / 9, contentMode: .fit)
                VStack {
                    HStack(spacing: 7) {
                        Label(item.kind == "Video" ? "LIVE VIDEO" : "STILL IMAGE", systemImage: item.kind == "Video" ? "play.fill" : "photo")
                            .font(.caption2.weight(.semibold)).padding(.horizontal, 9).padding(.vertical, 6)
                            .background(.regularMaterial, in: Capsule())
                        if isActive {
                            Label("Applied", systemImage: "checkmark.circle.fill")
                                .font(.caption2.weight(.semibold)).padding(.horizontal, 9).padding(.vertical, 6)
                                .background(.regularMaterial, in: Capsule())
                        }
                        Spacer(minLength: 0)
                        if isHovering {
                            Button(action: toggleFavorite) {
                                Image(systemName: item.isFavorite ? "heart.fill" : "heart")
                                    .foregroundStyle(item.isFavorite ? .pink : .primary)
                                    .padding(8).background(.regularMaterial, in: Circle())
                            }
                            .buttonStyle(.plain).help(item.isFavorite ? "Remove from favourites" : "Add to favourites")
                            Menu {
                                Button("View Details", action: select)
                                Button("Set as Wallpaper", action: apply)
                                Button(item.isFavorite ? "Remove from Favourites" : "Add to Favourites", action: toggleFavorite)
                            } label: { Image(systemName: "ellipsis").padding(8).background(.regularMaterial, in: Circle()) }
                                .menuStyle(.borderlessButton).help("More wallpaper actions")
                        } else if item.isFavorite {
                            Image(systemName: "heart.fill").foregroundStyle(.pink)
                                .padding(8).background(.regularMaterial, in: Circle()).accessibilityLabel("Favourite")
                        }
                    }
                    Spacer(minLength: 0)
                    HStack {
                        Spacer()
                        Button(action: apply) {
                            Label("Set wallpaper", systemImage: "desktopcomputer")
                                .labelStyle(.iconOnly).padding(10).background(.regularMaterial, in: Circle())
                        }
                        .buttonStyle(.plain).help("Set as wallpaper")
                    }
                }
                .padding(9)
            }
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(.white.opacity(isHovering ? 0.18 : 0.08)))
            .contentShape(RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
            .onTapGesture(perform: select)
            .onHover { isHovering = $0 }
            .scaleEffect(!reduceMotion && isHovering ? 1.012 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isHovering)

            Text(item.name).font(.headline).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                .frame(height: 42, alignment: .topLeading)
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Text(item.category).lineLimit(1)
                Spacer(minLength: 3)
                Text("\(item.width) × \(item.height)").monospacedDigit().lineLimit(1)
            }
            .font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 7) {
                Text(item.kind == "Video" ? "Video wallpaper" : "Image wallpaper")
                if let duration = item.duration, item.kind == "Video" {
                    Text("·")
                    Text("\(Int(duration.rounded())) sec")
                }
            }
            .font(.caption2).foregroundStyle(.tertiary).lineLimit(1)
        }
        .padding(10)
        .background(Color(nsColor: .controlBackgroundColor).opacity(0.34), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(isHovering ? 0.1 : 0.035)))
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .contain)
        .contextMenu {
            Button("View Details", action: select)
            Button("Set as Wallpaper", action: apply)
            Button(item.isFavorite ? "Remove from Favourites" : "Add to Favourites", action: toggleFavorite)
        }
    }
}
