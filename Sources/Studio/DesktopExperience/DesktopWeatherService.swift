import Combine
import CryptoKit
import Foundation

struct DesktopWeatherRequest: Hashable, Sendable {
    let locationName: String
    let latitude: Double
    let longitude: Double
    let contactEmail: String

    var locationKey: String { String(format: "%.2f,%.2f", locale: Locale(identifier: "en_US_POSIX"), latitude, longitude) }
    var userAgent: String { "Studio/1.0 (com.studio.desktop; contact: \(contactEmail))" }

    static func make(configuration: [String: String], contactEmail: String) -> Self? {
        guard let latitude = configuration["latitude"].flatMap(Double.init), (-90...90).contains(latitude),
              let longitude = configuration["longitude"].flatMap(Double.init), (-180...180).contains(longitude),
              isContactAddress(contactEmail) else { return nil }
        let roundedLatitude = (latitude * 100).rounded() / 100
        let roundedLongitude = (longitude * 100).rounded() / 100
        let location = String((configuration["locationName"] ?? "").prefix(80)).trimmingCharacters(in: .whitespacesAndNewlines)
        return Self(locationName: location.isEmpty ? "Selected location" : location,
                    latitude: roundedLatitude, longitude: roundedLongitude, contactEmail: contactEmail)
    }

    private static func isContactAddress(_ value: String) -> Bool {
        let parts = value.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "@", omittingEmptySubsequences: false)
        return parts.count == 2 && !parts[0].isEmpty && parts[1].contains(".")
    }
}

struct DesktopWeatherForecast: Codable, Equatable, Sendable {
    let time: Date
    let temperatureCelsius: Double
    let apparentTemperatureCelsius: Double?
    let windSpeedMetersPerSecond: Double?
    let relativeHumidityPercent: Double?
    let precipitationMillimeters: Double?
    let precipitationProbabilityPercent: Double?
    let symbolCode: String?
    var hourly: [HourlyPoint] = []
    var highCelsius: Double? = nil
    var lowCelsius: Double? = nil

    struct HourlyPoint: Codable, Equatable, Sendable {
        var time: Date
        var temperatureCelsius: Double
        var symbolCode: String?
    }

    static func parse(_ data: Data, now: Date = .now) throws -> Self {
        let root = try JSONDecoder().decode(Root.self, from: data)
        let formatter = ISO8601DateFormatter()
        guard let point = root.properties.timeseries.first(where: { formatter.date(from: $0.time).map { $0 >= now } ?? false })
                ?? root.properties.timeseries.first,
              let time = formatter.date(from: point.time),
              let temperature = point.data.instant.details.temperature else {
            throw ParseError.missingForecast
        }
        let upcoming = root.properties.timeseries.compactMap { entry -> HourlyPoint? in
            guard let date = formatter.date(from: entry.time), date >= now,
                  let temperature = entry.data.instant.details.temperature else { return nil }
            return HourlyPoint(time: date, temperatureCelsius: temperature,
                               symbolCode: entry.data.next1Hours?.summary?.symbolCode
                                ?? entry.data.next6Hours?.summary?.symbolCode
                                ?? entry.data.next12Hours?.summary?.symbolCode)
        }.prefix(8)
        let values = upcoming.map(\.temperatureCelsius)
        return Self(time: time,
                    temperatureCelsius: temperature,
                    apparentTemperatureCelsius: point.data.instant.details.apparentTemperature,
                    windSpeedMetersPerSecond: point.data.instant.details.windSpeed,
                    relativeHumidityPercent: point.data.instant.details.relativeHumidity,
                    precipitationMillimeters: point.data.next1Hours?.details.precipitation
                        ?? point.data.next6Hours?.details.precipitation,
                    precipitationProbabilityPercent: point.data.next1Hours?.details.precipitationProbability
                        ?? point.data.next6Hours?.details.precipitationProbability,
                    symbolCode: point.data.next1Hours?.summary?.symbolCode
                        ?? point.data.next6Hours?.summary?.symbolCode
                        ?? point.data.next12Hours?.summary?.symbolCode,
                    hourly: Array(upcoming), highCelsius: values.max(), lowCelsius: values.min())
    }

    private struct Root: Decodable { let properties: Properties }
    private struct Properties: Decodable { let timeseries: [TimeSeries] }
    private struct TimeSeries: Decodable { let time: String; let data: ForecastData }
    private struct ForecastData: Decodable {
        let instant: Instant
        let next1Hours: Period?
        let next6Hours: Period?
        let next12Hours: Period?
        enum CodingKeys: String, CodingKey { case instant; case next1Hours = "next_1_hours"; case next6Hours = "next_6_hours"; case next12Hours = "next_12_hours" }
    }
    private struct Instant: Decodable { let details: Details }
    private struct Period: Decodable { let summary: Summary?; let details: Details }
    private struct Summary: Decodable { let symbolCode: String?; enum CodingKeys: String, CodingKey { case symbolCode = "symbol_code" } }
    private struct Details: Decodable {
        let temperature: Double?
        let apparentTemperature: Double?
        let windSpeed: Double?
        let relativeHumidity: Double?
        let precipitation: Double?
        let precipitationProbability: Double?
        enum CodingKeys: String, CodingKey {
            case temperature = "air_temperature"
            case apparentTemperature = "apparent_air_temperature"
            case windSpeed = "wind_speed"
            case relativeHumidity = "relative_humidity"
            case precipitation = "precipitation_amount"
            case precipitationProbability = "probability_of_precipitation"
        }
    }
    enum ParseError: Error { case missingForecast }
}

struct DesktopWeatherCacheEntry: Codable, Equatable, Sendable {
    var forecast: DesktopWeatherForecast
    var fetchedAt: Date
    var lastModified: String?
    var refreshAfter: Date
}

struct DesktopWeatherCacheStore {
    let root: URL
    static var applicationSupportRoot: URL {
        let support = StudioStorageRoots.applicationSupport
        return support.appendingPathComponent("Studio/DesktopWidgets/Weather", isDirectory: true)
    }

    func load(for locationKey: String) -> DesktopWeatherCacheEntry? {
        guard let data = try? Data(contentsOf: fileURL(locationKey)), data.count <= 256 * 1_024 else { return nil }
        return try? JSONDecoder().decode(DesktopWeatherCacheEntry.self, from: data)
    }

    func save(_ entry: DesktopWeatherCacheEntry, for locationKey: String) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try JSONEncoder().encode(entry).write(to: fileURL(locationKey), options: .atomic)
        let files = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles])
            .filter { $0.pathExtension == "json" }
            .sorted {
                let first = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let second = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return first > second
            }
        for oldFile in files.dropFirst(32) { try? FileManager.default.removeItem(at: oldFile) }
    }

    private func fileURL(_ key: String) -> URL {
        let digest = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return root.appendingPathComponent("\(digest).json")
    }
}

enum DesktopWeatherState: Equatable {
    case loading
    case ready(DesktopWeatherForecast, updatedAt: Date, staleMessage: String?)
    case unavailable(String)
}

@MainActor
final class DesktopWeatherSampler: ObservableObject {
    static let requiredTermsVersion = "2026-11-05"
    @Published private(set) var states: [UUID: DesktopWeatherState] = [:]
    private var clients: [UUID: DesktopWeatherRequest] = [:]
    private var worker: Task<Void, Never>?
    private var workerID: UUID?
    private var timer: Task<Void, Never>?
    private var wake: AsyncStream<Void>.Continuation?
    private var lastNetworkRequestAt: Date?
    private let cache: DesktopWeatherCacheStore
    private let session: URLSession
    private let minimumRefreshInterval: TimeInterval = 3 * 60 * 60

    init(cache: DesktopWeatherCacheStore = DesktopWeatherCacheStore(root: DesktopWeatherCacheStore.applicationSupportRoot)) {
        self.cache = cache
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 30
        session = URLSession(configuration: configuration)
    }

    func configure(widgetID: UUID, request: DesktopWeatherRequest?, acceptedTerms: Bool) {
        guard acceptedTerms, let request else {
            clients.removeValue(forKey: widgetID)
            states[widgetID] = acceptedTerms
                ? .unavailable("Enter a valid location and maintainer contact to load a forecast.")
                : .unavailable("Read and accept the MET Norway API terms before enabling weather.")
            stopIfIdle()
            return
        }
        clients[widgetID] = request
        if let entry = cache.load(for: request.locationKey) {
            states[widgetID] = .ready(entry.forecast, updatedAt: entry.fetchedAt,
                                      staleMessage: entry.refreshAfter > .now ? nil : "Forecast may be outdated")
        } else {
            states[widgetID] = .loading
        }
        startIfNeeded()
        wake?.yield(())
    }

    func release(_ widgetID: UUID) {
        clients.removeValue(forKey: widgetID)
        states.removeValue(forKey: widgetID)
        stopIfIdle()
    }

    func stop() {
        clients.removeAll()
        states.removeAll()
        timer?.cancel(); timer = nil
        worker?.cancel(); worker = nil
        workerID = nil
        wake?.finish(); wake = nil
        session.invalidateAndCancel()
    }

    private func startIfNeeded() {
        guard worker == nil else { return }
        let stream = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
        wake = stream.continuation
        let generation = UUID()
        workerID = generation
        worker = Task { @MainActor [weak self] in
            for await _ in stream.stream {
                guard let self, !Task.isCancelled else { break }
                await self.refreshExpiredLocations()
            }
            if self?.workerID == generation {
                self?.worker = nil
                self?.workerID = nil
            }
        }
    }

    private func stopIfIdle() {
        guard clients.isEmpty else { return }
        timer?.cancel(); timer = nil
        worker?.cancel(); worker = nil
        workerID = nil
        wake?.finish(); wake = nil
    }

    private func refreshExpiredLocations() async {
        timer?.cancel(); timer = nil
        let unique = Dictionary(clients.values.map { ($0.locationKey, $0) }, uniquingKeysWith: { first, _ in first })
        for (key, request) in unique {
            guard !Task.isCancelled else { return }
            let cached = cache.load(for: key)
            let lastRequest = lastRequestDate(for: key)
            let requestCooldown = lastRequest?.addingTimeInterval(minimumRefreshInterval) ?? .distantPast
            let nextAllowed = max(cached?.refreshAfter ?? .distantPast, requestCooldown)
            if nextAllowed > .now {
                if let cached {
                    let stale = cached.refreshAfter <= .now
                    publish(cached, for: key, staleMessage: stale ? "Forecast may be outdated" : nil)
                } else {
                    for (id, client) in clients where client.locationKey == key {
                        states[id] = .unavailable("Weather refresh is rate-limited until the next allowed update.")
                    }
                }
                continue
            }
            if let lastNetworkRequestAt {
                let wait = 1 - Date.now.timeIntervalSince(lastNetworkRequestAt)
                if wait > 0 {
                    do { try await Task.sleep(for: .seconds(wait)) } catch { return }
                }
            }
            guard !Task.isCancelled else { return }
            lastNetworkRequestAt = .now
            recordRequest(for: key, at: .now)
            await fetch(request, cached: cached)
        }
        scheduleNextRefresh()
    }

    private func fetch(_ requestData: DesktopWeatherRequest, cached: DesktopWeatherCacheEntry?) async {
        var components = URLComponents(string: "https://api.met.no/weatherapi/locationforecast/2.0/compact")!
        components.queryItems = [
            URLQueryItem(name: "lat", value: String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), requestData.latitude)),
            URLQueryItem(name: "lon", value: String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), requestData.longitude))
        ]
        guard let url = components.url else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.setValue(requestData.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let lastModified = cached?.lastModified { request.setValue(lastModified, forHTTPHeaderField: "If-Modified-Since") }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw WeatherError.invalidResponse }
            let now = Date.now
            if http.statusCode == 304, let cached {
                var refreshed = cached
                refreshed.fetchedAt = now
                refreshed.refreshAfter = max(now.addingTimeInterval(minimumRefreshInterval), Self.expiresDate(http) ?? .distantPast)
                try cache.save(refreshed, for: requestData.locationKey)
                publish(refreshed, for: requestData.locationKey, staleMessage: nil)
            } else {
                guard (200..<300).contains(http.statusCode) else { throw WeatherError.httpStatus(http.statusCode) }
                let forecast = try DesktopWeatherForecast.parse(data, now: now)
                let entry = DesktopWeatherCacheEntry(forecast: forecast, fetchedAt: now,
                                                     lastModified: http.value(forHTTPHeaderField: "Last-Modified"),
                                                     refreshAfter: max(now.addingTimeInterval(minimumRefreshInterval), Self.expiresDate(http) ?? .distantPast))
                try cache.save(entry, for: requestData.locationKey)
                publish(entry, for: requestData.locationKey, staleMessage: nil)
            }
        } catch {
            if let cached {
                publish(cached, for: requestData.locationKey, staleMessage: "Couldn’t update: \(error.localizedDescription)")
            } else {
                for (id, client) in clients where client.locationKey == requestData.locationKey {
                    states[id] = .unavailable("Weather unavailable: \(error.localizedDescription)")
                }
            }
        }
    }

    private func publish(_ entry: DesktopWeatherCacheEntry, for locationKey: String, staleMessage: String?) {
        for (id, request) in clients where request.locationKey == locationKey {
            states[id] = .ready(entry.forecast, updatedAt: entry.fetchedAt, staleMessage: staleMessage)
        }
    }

    private func scheduleNextRefresh() {
        guard !clients.isEmpty else { return }
        let expirations = Set(clients.values.map(\.locationKey)).map { key in
            max(cache.load(for: key)?.refreshAfter ?? .distantPast,
                lastRequestDate(for: key)?.addingTimeInterval(minimumRefreshInterval) ?? .distantPast)
        }
        let next = expirations.min() ?? Date.now.addingTimeInterval(minimumRefreshInterval)
        let delay = max(1, next.timeIntervalSinceNow)
        timer = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            self?.wake?.yield(())
        }
    }

    private static func expiresDate(_ response: HTTPURLResponse) -> Date? {
        guard let value = response.value(forHTTPHeaderField: "Expires") else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss z"
        return formatter.date(from: value)
    }

    private func lastRequestDate(for key: String) -> Date? {
        let hash = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return UserDefaults.standard.object(forKey: "studio.weather.lastRequest.\(hash)") as? Date
    }

    private func recordRequest(for key: String, at date: Date) {
        let hash = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        UserDefaults.standard.set(date, forKey: "studio.weather.lastRequest.\(hash)")
    }

    private enum WeatherError: LocalizedError {
        case invalidResponse
        case httpStatus(Int)
        var errorDescription: String? {
            switch self {
            case .invalidResponse: "The weather service returned an invalid response."
            case .httpStatus(let code): "The weather service returned HTTP \(code)."
            }
        }
    }
}
