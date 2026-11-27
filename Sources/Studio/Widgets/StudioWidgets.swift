import SwiftUI
import WidgetKit
import AppKit

@main
struct StudioWidgetBundle: WidgetBundle {
    var body: some Widget {
        StudioClockWidget()
        StudioFavoriteWidget()
        StudioCountdownWidget()
    }
}

private struct ClockEntry: TimelineEntry { let date: Date }

private struct ClockProvider: TimelineProvider {
    func placeholder(in context: Context) -> ClockEntry { ClockEntry(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (ClockEntry) -> Void) { completion(ClockEntry(date: .now)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<ClockEntry>) -> Void) {
        let entry = ClockEntry(date: .now)
        completion(Timeline(entries: [entry], policy: .after(Calendar.current.date(byAdding: .hour, value: 6, to: .now) ?? .now.addingTimeInterval(21_600))))
    }
}

private struct ClockWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: ClockEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(entry.date, format: .dateTime.weekday(.wide).month(.abbreviated).day()).font(.caption.weight(.medium)).foregroundStyle(.white.opacity(0.78))
            Text(entry.date, style: .time).font(.system(size: family == .systemSmall ? 34 : 43, weight: .light, design: .rounded)).foregroundStyle(.white).minimumScaleFactor(0.7)
            if family != .systemSmall { Text("Make room for a little wonder.").font(.caption).foregroundStyle(.white.opacity(0.72)).lineLimit(1) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
        .padding(family == .systemSmall ? 14 : 18)
        .containerBackground(for: .widget) {
            LinearGradient(colors: [Color(red: 0.30, green: 0.38, blue: 0.30), Color(red: 0.11, green: 0.15, blue: 0.12)], startPoint: .topTrailing, endPoint: .bottomLeading)
        }
    }
}

private struct StudioClockWidget: Widget {
    let kind = "StudioClock"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ClockProvider()) { entry in ClockWidgetView(entry: entry) }
            .configurationDisplayName("Studio Clock")
            .description("A quiet clock and date for your desktop.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

private struct FavoriteEntry: TimelineEntry {
    let date: Date
    let name: String?
    let imageURL: URL?
}

private struct FavoriteProvider: TimelineProvider {
    func placeholder(in context: Context) -> FavoriteEntry { FavoriteEntry(date: .now, name: "Favourite wallpaper", imageURL: nil) }
    func getSnapshot(in context: Context, completion: @escaping (FavoriteEntry) -> Void) { completion(readEntry()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<FavoriteEntry>) -> Void) {
        completion(Timeline(entries: [readEntry()], policy: .after(.now.addingTimeInterval(21_600))))
    }

    private func readEntry() -> FavoriteEntry {
        let defaults = UserDefaults(suiteName: WidgetSharedData.appGroup)
        let name = defaults?.string(forKey: "favoriteName")
        let filename = defaults?.string(forKey: "favoritePoster")
        let container = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: WidgetSharedData.appGroup)
        let url = filename.flatMap { container?.appendingPathComponent($0) }
        return FavoriteEntry(date: .now, name: name, imageURL: url)
    }
}

private struct FavoriteWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: FavoriteEntry

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            if let imageURL = entry.imageURL, let image = NSImage(contentsOf: imageURL) {
                Image(nsImage: image).resizable().scaledToFill().frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
                LinearGradient(colors: [.clear, .black.opacity(0.72)], startPoint: .center, endPoint: .bottom)
            } else {
                Rectangle().fill(Color(red: 0.16, green: 0.18, blue: 0.15))
                Image(systemName: "heart").font(.system(size: 32, weight: .light)).foregroundStyle(.white.opacity(0.4)).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(entry.name ?? "Choose a favourite in Studio").font(.caption.weight(.semibold)).lineLimit(2)
                if family != .systemSmall { Text(entry.name == nil ? "Your artwork will appear here." : "Favourite wallpaper").font(.caption2).foregroundStyle(.white.opacity(0.78)) }
            }.foregroundStyle(.white).padding(14)
        }
        .containerBackground(.black, for: .widget)
    }
}

private struct StudioFavoriteWidget: Widget {
    let kind = WidgetSharedData.favoriteKind
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: FavoriteProvider()) { entry in FavoriteWidgetView(entry: entry) }
            .configurationDisplayName("Favourite Wallpaper")
            .description("Keep your favourite local wallpaper close at hand.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

private struct CountdownEntry: TimelineEntry {
    let date: Date
    let target: Date?
}

private struct CountdownProvider: TimelineProvider {
    func placeholder(in context: Context) -> CountdownEntry { CountdownEntry(date: .now, target: .now.addingTimeInterval(86_400)) }
    func getSnapshot(in context: Context, completion: @escaping (CountdownEntry) -> Void) { completion(CountdownEntry(date: .now, target: WidgetSharedData.countdownDate)) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<CountdownEntry>) -> Void) {
        let now = Date.now
        let entry = CountdownEntry(date: now, target: WidgetSharedData.countdownDate)
        completion(Timeline(entries: [entry], policy: .after(now.addingTimeInterval(3_600))))
    }
}

private struct CountdownWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: CountdownEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("COUNTDOWN").font(.caption2.weight(.semibold)).tracking(1.3).foregroundStyle(.white.opacity(0.65))
            if let target = entry.target {
                let seconds = max(0, Int(target.timeIntervalSince(entry.date)))
                let days = seconds / 86_400
                let hours = (seconds % 86_400) / 3_600
                Text("\(days)").font(.system(size: family == .systemSmall ? 42 : 52, weight: .light, design: .rounded)).foregroundStyle(.white).contentTransition(.numericText())
                Text("days until your date").font(.caption).foregroundStyle(.white.opacity(0.75))
                if family != .systemSmall { Text(target, format: .dateTime.month(.wide).day().year()).font(.caption2).foregroundStyle(.white.opacity(0.6)) }
                if family == .systemLarge { Text("\(hours) hours to go").font(.caption).foregroundStyle(.white.opacity(0.65)) }
            } else {
                Text("Set a date in Studio Settings").font(.headline).foregroundStyle(.white).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(18)
        .containerBackground(for: .widget) {
            LinearGradient(colors: [Color(red: 0.39, green: 0.30, blue: 0.23), Color(red: 0.17, green: 0.16, blue: 0.14)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}

private struct StudioCountdownWidget: Widget {
    let kind = "StudioCountdown"
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: CountdownProvider()) { entry in CountdownWidgetView(entry: entry) }
            .configurationDisplayName("Studio Countdown")
            .description("Count down to a date that matters to you.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
