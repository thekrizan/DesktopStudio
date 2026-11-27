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
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .bottomTrailing) {
                Group {
                    if let posterURL, let image = PosterImageCache.image(for: posterURL) {
                        Image(nsImage: image).resizable().scaledToFit()
                    } else {
                        Rectangle().fill(Color.white.opacity(0.06)).overlay(Image(systemName: "photo").foregroundStyle(.secondary))
                    }
                }
                .frame(maxWidth: .infinity).frame(height: 190)
                .background(Color.black.opacity(0.18))
                .clipShape(RoundedRectangle(cornerRadius: 9))
                Button(action: apply) {
                    Label("Set wallpaper", systemImage: "desktopcomputer")
                        .labelStyle(.iconOnly).padding(9).background(.regularMaterial, in: Circle())
                }
                .buttonStyle(.plain).help("Set as wallpaper").padding(8)
                VStack {
                    HStack {
                        Button(action: toggleFavorite) {
                            Image(systemName: item.isFavorite ? "heart.fill" : "heart")
                                .foregroundStyle(item.isFavorite ? .pink : .primary)
                                .padding(8).background(.regularMaterial, in: Circle())
                        }.buttonStyle(.plain).help(item.isFavorite ? "Remove from favourites" : "Add to favourites")
                        Spacer()
                        Menu {
                            Button("View Details", action: select)
                            Button("Set as Wallpaper", action: apply)
                            Button(item.isFavorite ? "Remove from Favourites" : "Add to Favourites", action: toggleFavorite)
                        } label: {
                            Image(systemName: "ellipsis").padding(8).background(.regularMaterial, in: Circle())
                        }.menuStyle(.borderlessButton).help("More wallpaper actions")
                    }
                    Spacer()
                }.padding(8).opacity(isHovering ? 1 : 0)
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: select)
            .onHover { isHovering = $0 }
            .scaleEffect(!reduceMotion && isHovering ? 1.012 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isHovering)
            Text(item.name).font(.headline).lineLimit(1)
            HStack(spacing: 6) {
                Text(item.kind)
                Text("·")
                Text("\(item.width) × \(item.height)")
                if isActive { Spacer(); Text("Active").foregroundStyle(.tint) }
            }
            .font(.caption).foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .contain)
        .contextMenu { Button("Set as Wallpaper", action: apply); Button("View Details", action: select); Button(item.isFavorite ? "Remove from Favourites" : "Add to Favourites", action: toggleFavorite) }
    }
}
