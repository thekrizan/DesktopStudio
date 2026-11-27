import Foundation
import WidgetKit
import OSLog

enum WidgetSharedData {
    static let appGroup = "group.com.studio.desktop"
    static let favoriteKind = "StudioFavoriteWallpaper"
    private static let logger = Logger(subsystem: "com.studio.desktop", category: "widgets")

    static func publishFavorite(from items: [Wallpaper], libraryRoot: URL) {
        guard let defaults = UserDefaults(suiteName: appGroup),
              let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) else {
            logger.info("Shared widget container is not available in this build")
            return
        }
        guard let item = items.first(where: \.isFavorite), let filename = item.posterFilename else {
            defaults.removeObject(forKey: "favoriteName")
            defaults.removeObject(forKey: "favoritePoster")
            WidgetCenter.shared.reloadTimelines(ofKind: favoriteKind)
            return
        }
        let source = libraryRoot.appendingPathComponent(filename)
        let destination = container.appendingPathComponent("studio-favorite.jpg")
        do {
            let data = try Data(contentsOf: source)
            try data.write(to: destination, options: .atomic)
            defaults.set(item.name, forKey: "favoriteName")
            defaults.set(destination.lastPathComponent, forKey: "favoritePoster")
            WidgetCenter.shared.reloadTimelines(ofKind: favoriteKind)
        } catch {
            let failure = error as NSError
            logger.error("Could not update shared favorite wallpaper (\(failure.domain, privacy: .public), \(failure.code, privacy: .public))")
        }
    }

    static var countdownDate: Date? {
        guard let defaults = UserDefaults(suiteName: appGroup), defaults.object(forKey: "countdownDate") != nil else { return nil }
        return Date(timeIntervalSince1970: defaults.double(forKey: "countdownDate"))
    }

    static func setCountdownDate(_ date: Date?) {
        guard let defaults = UserDefaults(suiteName: appGroup) else { return }
        if let date { defaults.set(date.timeIntervalSince1970, forKey: "countdownDate") }
        else { defaults.removeObject(forKey: "countdownDate") }
        WidgetCenter.shared.reloadTimelines(ofKind: "StudioCountdown")
    }
}
