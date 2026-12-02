import Foundation

enum DesktopWidgetKind: String, CaseIterable, Codable, Identifiable, Sendable {
    case clockDate, worldClock, calendarAgenda, weather, sunMoon
    case focusTimer, countdown, notes, tasks, appLauncher
    case cpuMonitor, memoryMonitor, networkMonitor, storageMonitor, batteryPower, developerStatus
    case nowPlaying, audioVisualiser, photoFrame, dailyInspiration

    static let desktopRuntimeAvailable: Set<Self> = [
        .clockDate, .worldClock, .calendarAgenda, .countdown, .focusTimer, .notes, .tasks,
        .cpuMonitor, .memoryMonitor, .networkMonitor, .storageMonitor, .batteryPower,
        .appLauncher, .sunMoon, .developerStatus, .weather, .photoFrame, .dailyInspiration, .nowPlaying, .audioVisualiser
    ]

    var id: String { rawValue }

    var title: String {
        switch self {
        case .clockDate: "Clock & Date"
        case .worldClock: "World Clock"
        case .calendarAgenda: "Calendar & Agenda"
        case .weather: "Weather"
        case .sunMoon: "Sun & Moon"
        case .focusTimer: "Focus Timer"
        case .countdown: "Countdown"
        case .notes: "Notes"
        case .tasks: "Tasks"
        case .appLauncher: "App Launcher"
        case .cpuMonitor: "CPU Monitor"
        case .memoryMonitor: "Memory Monitor"
        case .networkMonitor: "Network Monitor"
        case .storageMonitor: "Storage Monitor"
        case .batteryPower: "Battery & Power"
        case .developerStatus: "Developer Status"
        case .nowPlaying: "Now Playing"
        case .audioVisualiser: "Audio Visualiser"
        case .photoFrame: "Photo Frame"
        case .dailyInspiration: "Daily Inspiration"
        }
    }
}

struct DesktopTaskItem: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var title: String
    var isComplete: Bool
}

struct DesktopLaunchItem: Codable, Equatable, Identifiable, Sendable {
    var id: UUID
    var name: String
    var bundleIdentifier: String
}

struct DesktopSunMoonSnapshot: Equatable, Sendable {
    let sunrise: Date?
    let sunset: Date?
    let lunarIllumination: Double
    let lunarPhase: String
}

enum DesktopSunMoonCalculator {
    /// NOAA's compact solar-position equations; sunrise/sunset are approximate and use a
    /// 90.833° zenith to account for the solar disk and standard atmospheric refraction.
    static func snapshot(for instant: Date, latitude: Double, longitude: Double, timeZone: TimeZone) -> DesktopSunMoonSnapshot? {
        guard latitude.isFinite, (-90...90).contains(latitude), longitude.isFinite, (-180...180).contains(longitude) else { return nil }

        var localCalendar = Calendar(identifier: .gregorian)
        localCalendar.timeZone = timeZone
        let components = localCalendar.dateComponents([.year, .month, .day], from: instant)
        guard let year = components.year, let month = components.month, let day = components.day else { return nil }
        var utcCalendar = Calendar(identifier: .gregorian)
        utcCalendar.timeZone = TimeZone(secondsFromGMT: 0)!
        guard let utcMidnight = utcCalendar.date(from: DateComponents(year: year, month: month, day: day)),
              let dayOfYear = utcCalendar.ordinality(of: .day, in: .year, for: utcMidnight) else { return nil }
        let daysInYear = utcCalendar.range(of: .day, in: .year, for: utcMidnight)?.count ?? 365
        let gamma = 2 * Double.pi / Double(daysInYear) * (Double(dayOfYear) - 1)
        let equationOfTime = 229.18 * (0.000075 + 0.001868 * cos(gamma) - 0.032077 * sin(gamma)
                                      - 0.014615 * cos(2 * gamma) - 0.040849 * sin(2 * gamma))
        let declination = 0.006918 - 0.399912 * cos(gamma) + 0.070257 * sin(gamma)
            - 0.006758 * cos(2 * gamma) + 0.000907 * sin(2 * gamma)
            - 0.002697 * cos(3 * gamma) + 0.00148 * sin(3 * gamma)
        let latitudeRadians = latitude * .pi / 180
        let cosineHourAngle = (cos(90.833 * .pi / 180) / (cos(latitudeRadians) * cos(declination)))
            - tan(latitudeRadians) * tan(declination)
        let hourAngle: Double? = (-1...1).contains(cosineHourAngle) ? acos(cosineHourAngle) * 180 / .pi : nil
        let sunrise: Date?
        let sunset: Date?
        if let hourAngle {
            sunrise = utcMidnight.addingTimeInterval((720 - 4 * (longitude + hourAngle) - equationOfTime) * 60)
            sunset = utcMidnight.addingTimeInterval((720 - 4 * (longitude - hourAngle) - equationOfTime) * 60)
        } else {
            sunrise = nil
            sunset = nil
        }

        let julianDay = instant.timeIntervalSince1970 / 86_400 + 2_440_587.5
        let synodicMonth = 29.530588853
        let phase = ((julianDay - 2_451_550.1) / synodicMonth).truncatingRemainder(dividingBy: 1).normalizedFraction
        let illumination = (1 - cos(2 * .pi * phase)) / 2
        let phaseName: String
        switch phase {
        case 0.00..<0.03, 0.97..<1.00: phaseName = "New Moon"
        case 0.03..<0.22: phaseName = "Waxing Crescent"
        case 0.22..<0.28: phaseName = "First Quarter"
        case 0.28..<0.47: phaseName = "Waxing Gibbous"
        case 0.47..<0.53: phaseName = "Full Moon"
        case 0.53..<0.72: phaseName = "Waning Gibbous"
        case 0.72..<0.78: phaseName = "Last Quarter"
        default: phaseName = "Waning Crescent"
        }
        return DesktopSunMoonSnapshot(sunrise: sunrise, sunset: sunset, lunarIllumination: illumination, lunarPhase: phaseName)
    }
}

private extension Double {
    var normalizedFraction: Double { (truncatingRemainder(dividingBy: 1) + 1).truncatingRemainder(dividingBy: 1) }
}

/// Schema-versioned, declarative layout data. It contains stable display IDs and wallpaper IDs,
/// never executable widget code or transient AppKit/AVFoundation objects.
struct DesktopWidgetDocument: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1

    var schemaVersion: Int
    var activeSceneID: UUID?
    var scenes: [DesktopScene]

    init(schemaVersion: Int = Self.currentSchemaVersion, activeSceneID: UUID? = nil, scenes: [DesktopScene] = []) {
        self.schemaVersion = schemaVersion
        self.activeSceneID = activeSceneID
        self.scenes = scenes
    }

    func validated() throws -> Self {
        guard schemaVersion == Self.currentSchemaVersion else { throw ValidationError.unsupportedSchema(schemaVersion) }
        guard Set(scenes.map(\.id)).count == scenes.count else { throw ValidationError.duplicateSceneID }
        guard Set(scenes.map { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }).count == scenes.count else {
            throw ValidationError.duplicateSceneName
        }
        if let activeSceneID, !scenes.contains(where: { $0.id == activeSceneID }) { throw ValidationError.unknownActiveScene }
        for scene in scenes { try scene.validate() }
        return self
    }

    enum ValidationError: Error, Equatable {
        case unsupportedSchema(Int)
        case duplicateSceneID
        case duplicateSceneName
        case unknownActiveScene
        case emptySceneName
        case duplicateWidgetID
        case invalidDisplayID
        case invalidGeometry
        case invalidConfiguration
    }
}

struct DesktopScene: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var name: String
    var wallpaperAssignments: [String: UUID]
    var widgets: [DesktopWidgetInstance]
    var packageID: String? = nil
    var preferredWallpaperContentID: String? = nil
    var themeTokens: [String: String] = [:]
    var performanceProfile: String = "automatic"

    init(id: UUID, name: String, wallpaperAssignments: [String: UUID], widgets: [DesktopWidgetInstance],
         packageID: String? = nil, preferredWallpaperContentID: String? = nil,
         themeTokens: [String: String] = [:], performanceProfile: String = "automatic") {
        self.id = id
        self.name = name
        self.wallpaperAssignments = wallpaperAssignments
        self.widgets = widgets
        self.packageID = packageID
        self.preferredWallpaperContentID = preferredWallpaperContentID
        self.themeTokens = themeTokens
        self.performanceProfile = performanceProfile
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, wallpaperAssignments, widgets, packageID, preferredWallpaperContentID, themeTokens, performanceProfile
    }

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        wallpaperAssignments = try values.decodeIfPresent([String: UUID].self, forKey: .wallpaperAssignments) ?? [:]
        widgets = try values.decodeIfPresent([DesktopWidgetInstance].self, forKey: .widgets) ?? []
        packageID = try values.decodeIfPresent(String.self, forKey: .packageID)
        preferredWallpaperContentID = try values.decodeIfPresent(String.self, forKey: .preferredWallpaperContentID)
        themeTokens = try values.decodeIfPresent([String: String].self, forKey: .themeTokens) ?? [:]
        performanceProfile = try values.decodeIfPresent(String.self, forKey: .performanceProfile) ?? "automatic"
    }

    func validate() throws {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw DesktopWidgetDocument.ValidationError.emptySceneName }
        guard wallpaperAssignments.keys.allSatisfy({ UUID(uuidString: $0) != nil }) else { throw DesktopWidgetDocument.ValidationError.invalidDisplayID }
        if let packageID, packageID.range(of: "^[a-z0-9]+(?:-[a-z0-9]+)*$", options: .regularExpression) == nil {
            throw DesktopWidgetDocument.ValidationError.invalidConfiguration
        }
        if let preferredWallpaperContentID,
           preferredWallpaperContentID.range(of: "^[a-z0-9][a-z0-9._:-]{0,127}$", options: .regularExpression) == nil {
            throw DesktopWidgetDocument.ValidationError.invalidConfiguration
        }
        guard ["automatic", "efficient", "maximum"].contains(performanceProfile), themeTokens.count <= 32,
              themeTokens.allSatisfy({ key, value in !key.isEmpty && key.count <= 64 && value.count <= 128 }) else {
            throw DesktopWidgetDocument.ValidationError.invalidConfiguration
        }
        guard Set(widgets.map(\.id)).count == widgets.count else { throw DesktopWidgetDocument.ValidationError.duplicateWidgetID }
        for widget in widgets { try widget.validate() }
    }
}

/// Versioned, declarative first-party or imported desktop Scene. It contains stable
/// catalogue IDs and widget values only; it cannot carry executable code or file paths.
struct DesktopScenePackage: Codable, Equatable, Identifiable, Sendable {
    static let currentSchemaVersion = 1
    static let unassignedWallpaperContentID = "studio:scene-wallpaper-unassigned"

    var schemaVersion: Int
    var id: String
    var name: String
    var summary: String
    var wallpaperContentID: String
    var resolvedWallpaperContentID: String? {
        wallpaperContentID == Self.unassignedWallpaperContentID ? nil : wallpaperContentID
    }
    var wallpaperFallback: String
    var performanceProfile: String
    var themeTokens: [String: String]
    var widgets: [WidgetPreset]

    enum DisplayRole: String, Codable, Sendable {
        case primary
        case allDisplays
        case builtInDisplays
        case externalDisplays
    }

    struct WidgetPreset: Codable, Equatable, Sendable {
        var kind: DesktopWidgetKind
        var displayRole: DisplayRole = .primary
        var x: Double
        var y: Double
        var width: Double
        var height: Double
        var configuration: [String: String] = [:]

        private enum CodingKeys: String, CodingKey { case kind, displayRole, x, y, width, height, configuration }

        init(kind: DesktopWidgetKind, displayRole: DisplayRole = .primary, x: Double, y: Double,
             width: Double, height: Double, configuration: [String: String] = [:]) {
            self.kind = kind
            self.displayRole = displayRole
            self.x = x
            self.y = y
            self.width = width
            self.height = height
            self.configuration = configuration
        }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            kind = try values.decode(DesktopWidgetKind.self, forKey: .kind)
            displayRole = try values.decodeIfPresent(DisplayRole.self, forKey: .displayRole) ?? .primary
            x = try values.decode(Double.self, forKey: .x)
            y = try values.decode(Double.self, forKey: .y)
            width = try values.decode(Double.self, forKey: .width)
            height = try values.decode(Double.self, forKey: .height)
            configuration = try values.decodeIfPresent([String: String].self, forKey: .configuration) ?? [:]
        }
    }

    enum ValidationError: Error, Equatable {
        case unsupportedSchema
        case invalidIdentifier
        case invalidText
        case invalidWallpaperReference
        case unsupportedWidget(DesktopWidgetKind)
        case invalidWidgetLayout
        case invalidTheme
    }

    func validated() throws -> Self {
        guard schemaVersion == Self.currentSchemaVersion else { throw ValidationError.unsupportedSchema }
        guard id.range(of: "^[a-z0-9]+(?:-[a-z0-9]+)*$", options: .regularExpression) != nil else { throw ValidationError.invalidIdentifier }
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !wallpaperFallback.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw ValidationError.invalidText }
        guard wallpaperContentID.range(of: "^[a-z0-9][a-z0-9._:-]{0,127}$", options: .regularExpression) != nil else {
            throw ValidationError.invalidWallpaperReference
        }
        guard ["automatic", "efficient", "maximum"].contains(performanceProfile) else { throw ValidationError.invalidText }
        guard widgets.count <= 20 else { throw ValidationError.invalidWidgetLayout }
        for preset in widgets {
            guard DesktopWidgetKind.desktopRuntimeAvailable.contains(preset.kind) else { throw ValidationError.unsupportedWidget(preset.kind) }
            let probe = DesktopWidgetInstance(id: UUID(), kind: preset.kind, displayID: UUID().uuidString,
                                              x: preset.x, y: preset.y, width: preset.width, height: preset.height,
                                              isLocked: false, groupID: nil, configuration: preset.configuration)
            do { try probe.validate() } catch { throw ValidationError.invalidWidgetLayout }
        }
        guard themeTokens.count <= 32,
              themeTokens.allSatisfy({ key, value in
                  !key.isEmpty && key.count <= 64 && value.count <= 128
              }) else { throw ValidationError.invalidTheme }
        return self
    }

    static let firstParty: [Self] = [
        Self(schemaVersion: 1, id: "cosmic-observatory", name: "Cosmic Observatory",
             summary: "Space imagery with time, sky, and local forecast context.",
             wallpaperContentID: "nasa-black-hole-pair-simulation", wallpaperFallback: "Keep the current wallpaper if the space video is not installed.",
             performanceProfile: "automatic", themeTokens: ["background": "#171916", "accent": "#A1AA8D", "text": "#F0EEE6"],
             widgets: [
                .init(kind: .clockDate, x: 0.05, y: 0.06, width: 0.25, height: 0.20),
                .init(kind: .worldClock, displayRole: .externalDisplays, x: 0.05, y: 0.30, width: 0.28, height: 0.25),
                .init(kind: .sunMoon, displayRole: .externalDisplays, x: 0.72, y: 0.06, width: 0.23, height: 0.22),
                .init(kind: .weather, x: 0.72, y: 0.32, width: 0.23, height: 0.27)
             ]),
        Self(schemaVersion: 1, id: "abyss", name: "Abyss",
             summary: "A deep-ocean atmosphere with restrained wallpaper controls.",
             wallpaperContentID: "noaa-crossota-jellyfish", wallpaperFallback: "Keep the current wallpaper if Crossota Jellyfish is not installed.",
             performanceProfile: "efficient", themeTokens: ["background": "#101C21", "accent": "#55B7B2", "text": "#E3F1EF"],
             widgets: [
                .init(kind: .clockDate, x: 0.05, y: 0.06, width: 0.25, height: 0.20),
                .init(kind: .photoFrame, x: 0.69, y: 0.06, width: 0.27, height: 0.40),
                .init(kind: .audioVisualiser, x: 0.69, y: 0.50, width: 0.27, height: 0.16),
                .init(kind: .nowPlaying, displayRole: .externalDisplays, x: 0.69, y: 0.72, width: 0.27, height: 0.22)
             ]),
        Self(schemaVersion: 1, id: "neo-tokyo", name: "Neo Tokyo",
             summary: "A city-night layout with practical network and weather panels.",
             wallpaperContentID: "studio:neo-tokyo-rain", wallpaperFallback: "Keep the current wallpaper until a licensed rainy-city asset is installed.",
             performanceProfile: "automatic", themeTokens: ["background": "#191B1B", "accent": "#B58A6A", "text": "#F0EEE6"],
             widgets: [
                .init(kind: .clockDate, x: 0.05, y: 0.06, width: 0.25, height: 0.20),
                .init(kind: .weather, x: 0.05, y: 0.30, width: 0.24, height: 0.26),
                .init(kind: .networkMonitor, displayRole: .externalDisplays, x: 0.75, y: 0.06, width: 0.20, height: 0.19),
                .init(kind: .appLauncher, x: 0.74, y: 0.78, width: 0.22, height: 0.16),
                .init(kind: .nowPlaying, x: 0.70, y: 0.52, width: 0.27, height: 0.22)
             ]),
        Self(schemaVersion: 1, id: "solstice", name: "Solstice",
             summary: "A low-resource nature layout designed for time-aware image changes.",
             wallpaperContentID: "studio:solstice-nature-dynamic", wallpaperFallback: "Keep the current wallpaper until a compatible nature image sequence is installed.",
             performanceProfile: "efficient", themeTokens: ["background": "#20231E", "accent": "#A1AA8D", "text": "#F0EEE6"],
             widgets: [
                .init(kind: .clockDate, x: 0.05, y: 0.06, width: 0.25, height: 0.20),
                .init(kind: .calendarAgenda, x: 0.05, y: 0.30, width: 0.27, height: 0.25),
                .init(kind: .weather, x: 0.72, y: 0.06, width: 0.23, height: 0.27),
                .init(kind: .focusTimer, x: 0.72, y: 0.38, width: 0.23, height: 0.22, configuration: ["durationMinutes": "25"]),
                .init(kind: .sunMoon, x: 0.72, y: 0.66, width: 0.23, height: 0.22)
             ]),
        Self(schemaVersion: 1, id: "command-centre", name: "Command Centre",
             summary: "Developer-focused system status, tasks, notes, and focus controls.",
             wallpaperContentID: "nasa-earth-at-night", wallpaperFallback: "Keep the current wallpaper if Earth at Night is not installed.",
             performanceProfile: "efficient", themeTokens: ["background": "#171A1C", "accent": "#8BA7B2", "text": "#EBEEF0"],
             widgets: [
                .init(kind: .cpuMonitor, x: 0.04, y: 0.05, width: 0.21, height: 0.18),
                .init(kind: .memoryMonitor, x: 0.27, y: 0.05, width: 0.21, height: 0.18),
                .init(kind: .networkMonitor, x: 0.50, y: 0.05, width: 0.21, height: 0.18),
                .init(kind: .storageMonitor, x: 0.73, y: 0.05, width: 0.23, height: 0.18),
                .init(kind: .developerStatus, x: 0.04, y: 0.28, width: 0.25, height: 0.20),
                .init(kind: .tasks, x: 0.72, y: 0.28, width: 0.24, height: 0.28),
                .init(kind: .notes, x: 0.04, y: 0.53, width: 0.35, height: 0.34),
                .init(kind: .focusTimer, x: 0.72, y: 0.62, width: 0.24, height: 0.22, configuration: ["durationMinutes": "25"])
             ])
    ]
}

enum DesktopScenePackageExportError: Error, Equatable {
    case invalidDisplayTopology
    case disconnectedWidgetDisplay
    case multipleDisplaysOfSameRole
    case incompleteWallpaperAssignments
    case wallpaperUnavailable
    case differentWallpapersPerDisplay
}

enum DesktopScenePackageExporter {
    static func makePackage(from scene: DesktopScene,
                            displays: [DesktopSceneDisplayTarget],
                            wallpaperContentIDs: [UUID: String]) throws -> DesktopScenePackage {
        guard !displays.isEmpty,
              Set(displays.map(\.id)).count == displays.count,
              displays.allSatisfy({ UUID(uuidString: $0.id) != nil }),
              displays.contains(where: \.isPrimary) else {
            throw DesktopScenePackageExportError.invalidDisplayTopology
        }
        let builtInCount = displays.filter(\.isBuiltIn).count
        let externalCount = displays.filter { !$0.isBuiltIn }.count
        guard builtInCount <= 1, externalCount <= 1 else {
            throw DesktopScenePackageExportError.multipleDisplaysOfSameRole
        }
        let displaysByID = Dictionary(uniqueKeysWithValues: displays.map { ($0.id, $0) })
        let widgets = try scene.widgets.map { widget -> DesktopScenePackage.WidgetPreset in
            guard let display = displaysByID[widget.displayID] else {
                throw DesktopScenePackageExportError.disconnectedWidgetDisplay
            }
            let role: DesktopScenePackage.DisplayRole
            if display.isPrimary { role = .primary }
            else if display.isBuiltIn { role = .builtInDisplays }
            else { role = .externalDisplays }
            return .init(kind: widget.kind, displayRole: role,
                         x: widget.x, y: widget.y, width: widget.width, height: widget.height,
                         configuration: widget.configuration)
        }

        let connectedAssignments = displays.compactMap { display -> UUID? in
            scene.wallpaperAssignments[display.id]
        }
        if !connectedAssignments.isEmpty && connectedAssignments.count != displays.count {
            throw DesktopScenePackageExportError.incompleteWallpaperAssignments
        }
        var contentIDs = Set<String>()
        for wallpaperID in connectedAssignments {
            guard let contentID = wallpaperContentIDs[wallpaperID] else {
                throw DesktopScenePackageExportError.wallpaperUnavailable
            }
            contentIDs.insert(contentID)
        }
        guard contentIDs.count <= 1 else {
            throw DesktopScenePackageExportError.differentWallpapersPerDisplay
        }
        let wallpaperContentID = contentIDs.first ?? scene.preferredWallpaperContentID ?? DesktopScenePackage.unassignedWallpaperContentID
        let slug = scene.name.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }
            .joined(separator: "-")
        let package = DesktopScenePackage(
            schemaVersion: DesktopScenePackage.currentSchemaVersion,
            id: "studio-\(slug.isEmpty ? "scene" : slug)-\(UUID().uuidString.lowercased())",
            name: scene.name,
            summary: "Custom desktop Scene exported from Studio.",
            wallpaperContentID: wallpaperContentID,
            wallpaperFallback: "Keep the current wallpaper if this content is not installed.",
            performanceProfile: scene.performanceProfile,
            themeTokens: scene.themeTokens,
            widgets: widgets
        )
        return try package.validated()
    }
}

struct DesktopSceneDisplayTarget: Equatable, Sendable {
    let id: String
    let isPrimary: Bool
    let isBuiltIn: Bool

    init(id: String, isPrimary: Bool, isBuiltIn: Bool = false) {
        self.id = id
        self.isPrimary = isPrimary
        self.isBuiltIn = isBuiltIn
    }
}

struct DesktopWidgetInstance: Codable, Identifiable, Equatable, Sendable {
    var id: UUID
    var kind: DesktopWidgetKind
    /// Persistent CGDisplay UUID string. Empty IDs are rejected; screen-array indices are never stored.
    var displayID: String
    /// Normalized logical-display geometry, in the 0...1 range.
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    var isLocked: Bool
    var groupID: UUID?
    /// Declarative string values only. Downloaded widget packages cannot add executable behavior.
    var configuration: [String: String]

    func validate() throws {
        guard UUID(uuidString: displayID) != nil else { throw DesktopWidgetDocument.ValidationError.invalidDisplayID }
        let values = [x, y, width, height]
        guard values.allSatisfy(\.isFinite), x >= 0, y >= 0, width > 0, height > 0,
              width <= 1, height <= 1, x + width <= 1, y + height <= 1 else {
            throw DesktopWidgetDocument.ValidationError.invalidGeometry
        }
        guard configuration.count <= 64,
              configuration.allSatisfy({ key, value in
                  !key.isEmpty && key.count <= 80 && value.count <= 2_000
              }) else { throw DesktopWidgetDocument.ValidationError.invalidConfiguration }
    }
}

enum DesktopWidgetResizeDirection: String, CaseIterable, Sendable {
    case top, bottom, left, right, topLeft, topRight, bottomLeft, bottomRight
}

enum DesktopWidgetInteractionMath {
    static func globalFrame(x: Double, y: Double, width: Double, height: Double, in display: CGRect) -> CGRect {
        CGRect(x: display.minX + x * display.width, y: display.minY + y * display.height,
               width: width * display.width, height: height * display.height)
    }

    static func normalizedFrame(_ rect: CGRect, in display: CGRect) -> (x: Double, y: Double, width: Double, height: Double) {
        guard display.width > 0, display.height > 0 else { return (0, 0, 0.12, 0.12) }
        let width = min(max(rect.width / display.width, 0.12), 1)
        let height = min(max(rect.height / display.height, 0.12), 1)
        let x = min(max((rect.minX - display.minX) / display.width, 0), 1 - width)
        let y = min(max((rect.minY - display.minY) / display.height, 0), 1 - height)
        return (x, y, min(width, 1 - x), min(height, 1 - y))
    }

    static func moved(_ start: CGRect, by translation: CGSize, within displays: [CGRect]) -> CGRect {
        guard !displays.isEmpty else { return start.offsetBy(dx: translation.width, dy: translation.height) }
        let proposed = start.offsetBy(dx: translation.width, dy: translation.height)
        let display = nearestDisplay(to: CGPoint(x: proposed.midX, y: proposed.midY), in: displays)
        let width = min(start.width, display.width)
        let height = min(start.height, display.height)
        return CGRect(x: min(max(proposed.minX, display.minX), display.maxX - width),
                      y: min(max(proposed.minY, display.minY), display.maxY - height), width: width, height: height)
    }

    static func resized(_ start: CGRect, by translation: CGSize, direction: DesktopWidgetResizeDirection,
                        within bounds: CGRect, minimum: CGSize = CGSize(width: 180, height: 120),
                        maximum: CGSize? = nil) -> CGRect {
        let maxSize = maximum ?? bounds.size
        let minWidth = min(minimum.width, bounds.width), minHeight = min(minimum.height, bounds.height)
        let maxWidth = min(maxSize.width, bounds.width), maxHeight = min(maxSize.height, bounds.height)
        var minX = start.minX, maxX = start.maxX, minY = start.minY, maxY = start.maxY
        let movesLeft = [.left, .topLeft, .bottomLeft].contains(direction)
        let movesRight = [.right, .topRight, .bottomRight].contains(direction)
        let movesBottom = [.bottom, .bottomLeft, .bottomRight].contains(direction)
        let movesTop = [.top, .topLeft, .topRight].contains(direction)
        if movesLeft {
            minX = min(max(start.minX + translation.width, max(bounds.minX, maxX - maxWidth)), maxX - minWidth)
        } else if movesRight {
            maxX = max(min(start.maxX + translation.width, min(bounds.maxX, minX + maxWidth)), minX + minWidth)
        }
        if movesBottom {
            minY = min(max(start.minY + translation.height, max(bounds.minY, maxY - maxHeight)), maxY - minHeight)
        } else if movesTop {
            maxY = max(min(start.maxY + translation.height, min(bounds.maxY, minY + maxHeight)), minY + minHeight)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    static func nearestDisplay(to point: CGPoint, in displays: [CGRect]) -> CGRect {
        displays.first(where: { $0.contains(point) }) ?? displays.min { lhs, rhs in
            distanceSquared(point, to: lhs) < distanceSquared(point, to: rhs)
        } ?? .zero
    }

    private static func distanceSquared(_ point: CGPoint, to rect: CGRect) -> CGFloat {
        let dx = max(max(rect.minX - point.x, 0), point.x - rect.maxX)
        let dy = max(max(rect.minY - point.y, 0), point.y - rect.maxY)
        return dx * dx + dy * dy
    }
}

enum DesktopWidgetAlignment: CaseIterable, Hashable, Sendable {
    case left
    case horizontalCenter
    case right
    case top
    case verticalCenter
    case bottom

    var title: String {
        switch self {
        case .left: "Left"
        case .horizontalCenter: "Center Horizontally"
        case .right: "Right"
        case .top: "Top"
        case .verticalCenter: "Center Vertically"
        case .bottom: "Bottom"
        }
    }
}

enum DesktopWidgetLayoutMath {
    /// Finds an unobstructed default cell for a newly added desktop widget.
    /// Coordinates use normalized display space with a small edge margin and inter-widget gap.
    static func firstAvailablePlacement(occupied: [CGRect], width: Double = 0.22,
                                        height: Double = 0.17, gap: Double = 0.02,
                                        margin: Double = 0.03) -> CGRect? {
        guard width.isFinite, height.isFinite, gap.isFinite, margin.isFinite,
              width > 0, height > 0, gap >= 0, margin >= 0,
              width + 2 * margin <= 1, height + 2 * margin <= 1 else { return nil }
        let columns = Int(floor((1 - 2 * margin + gap) / (width + gap)))
        let rows = Int(floor((1 - 2 * margin + gap) / (height + gap)))
        guard columns > 0, rows > 0 else { return nil }

        for row in 0..<rows {
            for column in (0..<columns).reversed() {
                let x = margin + Double(column) * (width + gap)
                let y = 1 - margin - height - Double(row) * (height + gap)
                let candidate = CGRect(x: x, y: y, width: width, height: height)
                let padded = candidate.insetBy(dx: -gap / 2, dy: -gap / 2)
                if occupied.allSatisfy({ !padded.intersects($0) }) { return candidate }
            }
        }
        return nil
    }

    /// Widget coordinates are normalized from the display's lower-left origin.
    static func alignedRect(x: Double, y: Double, width: Double, height: Double,
                            to alignment: DesktopWidgetAlignment) -> CGRect {
        var result = CGRect(x: x, y: y, width: width, height: height)
        switch alignment {
        case .left: result.origin.x = 0
        case .horizontalCenter: result.origin.x = (1 - width) / 2
        case .right: result.origin.x = 1 - width
        case .top: result.origin.y = 1 - height
        case .verticalCenter: result.origin.y = (1 - height) / 2
        case .bottom: result.origin.y = 0
        }
        return result
    }

    static func snappedOrigin(x: Double, y: Double, width: Double, height: Double,
                              displayWidth: Double, displayHeight: Double,
                              gridPoints: Double = 16) -> CGPoint {
        guard displayWidth.isFinite, displayHeight.isFinite,
              displayWidth > 0, displayHeight > 0, gridPoints.isFinite, gridPoints > 0 else {
            return CGPoint(x: x, y: y)
        }
        let maximumX = max(0, 1 - width)
        let maximumY = max(0, 1 - height)
        let candidateX = (min(max(x, 0), maximumX) * displayWidth / gridPoints).rounded() * gridPoints / displayWidth
        let candidateY = (min(max(y, 0), maximumY) * displayHeight / gridPoints).rounded() * gridPoints / displayHeight
        return CGPoint(x: min(max(candidateX, 0), maximumX), y: min(max(candidateY, 0), maximumY))
    }
}

struct DesktopWidgetDocumentStore {
    let fileURL: URL

    static var applicationSupportURL: URL {
        let root = StudioStorageRoots.applicationSupport
        return root.appendingPathComponent("Studio/DesktopWidgets/scenes.json")
    }

    func load() throws -> DesktopWidgetDocument {
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return DesktopWidgetDocument() }
        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder().decode(DesktopWidgetDocument.self, from: data).validated()
    }

    func save(_ document: DesktopWidgetDocument) throws {
        let checked = try document.validated()
        let directory = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(checked).write(to: fileURL, options: .atomic)
    }
}
