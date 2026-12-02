import SwiftUI

/// Semantic tokens shared by desktop widget renderers. Palette values are deliberately
/// quiet so the wallpaper remains the visual foundation of each display.
enum StudioWidgetPalette: String, CaseIterable, Identifiable, Sendable {
    case obsidian = "Obsidian"
    case glacier = "Glacier"
    case ember = "Ember"
    case verdant = "Verdant"
    case dusk = "Dusk"
    case rosewood = "Rosewood"
    case paper = "Paper"
    case monochrome = "Monochrome"
    case followScene = "Follow Scene"

    var id: String { rawValue }
    var backgroundHex: String {
        switch self {
        case .obsidian: "111418"
        case .glacier: "12272D"
        case .ember: "271B17"
        case .verdant: "17251D"
        case .dusk: "211D2B"
        case .rosewood: "291F25"
        case .paper: "F3F0E8"
        case .monochrome: "111112"
        case .followScene: "171916"
        }
    }
    var surfaceHex: String {
        switch self {
        case .obsidian: "1B2128"
        case .glacier: "1F3A40"
        case .ember: "3A2821"
        case .verdant: "26382C"
        case .dusk: "322A40"
        case .rosewood: "3A2B34"
        case .paper: "FFFFFF"
        case .monochrome: "272729"
        case .followScene: "252720"
        }
    }
    var accentHex: String {
        switch self {
        case .obsidian: "A9C4BC"
        case .glacier: "8ECBD0"
        case .ember: "E9A776"
        case .verdant: "A6C68C"
        case .dusk: "B7A0E2"
        case .rosewood: "DDA7B8"
        case .paper: "758D72"
        case .monochrome: "D0D0D0"
        case .followScene: "A1AA8D"
        }
    }
    var foregroundHex: String { self == .paper ? "252923" : "F0F1EE" }
    var secondaryHex: String { self == .paper ? "5E625B" : "B9C0BC" }
    var dividerHex: String { self == .paper ? "66705F" : "FFFFFF" }
}

enum StudioWidgetMaterial: String, CaseIterable, Identifiable, Sendable {
    case frosted = "Frosted"
    case tinted = "Tinted"
    case solidDark = "Solid Dark"
    case solidLight = "Solid Light"
    case glass = "Glass"
    case liquid = "Liquid-inspired"
    case liquidDark = "Liquid Dark-inspired"
    case bare = "Bare"
    var id: String { rawValue }
}

enum StudioWidgetTypeface: String, CaseIterable, Identifiable, Sendable {
    case system = "SF Pro"
    case rounded = "SF Rounded"
    case serif = "New York"
    case monospaced = "SF Mono"
    var id: String { rawValue }
}

enum StudioWidgetShape: String, CaseIterable, Identifiable, Sendable {
    case rounded = "Rounded Rectangle"
    case circle = "Circle"
    case pill = "Pill"
    case borderless = "Borderless"
    var id: String { rawValue }
}

enum StudioWidgetSize: String, CaseIterable, Identifiable, Sendable {
    case mini = "Mini"
    case small = "Small"
    case medium = "Medium"
    case large = "Large"
    case tall = "Tall"
    case wide = "Wide"
    case largeWide = "Large Wide"
    case ultraWide = "Ultra Wide"
    var id: String { rawValue }
}

extension DesktopWidgetKind {
    var galleryCategory: String {
        switch self {
        case .clockDate, .worldClock, .calendarAgenda, .focusTimer, .countdown: "Time & Focus"
        case .weather, .sunMoon: "Weather & Nature"
        case .notes, .tasks, .appLauncher: "Productivity"
        case .cpuMonitor, .memoryMonitor, .networkMonitor, .storageMonitor, .batteryPower: "System"
        case .developerStatus: "Developer"
        case .nowPlaying, .audioVisualiser: "Media"
        case .photoFrame, .dailyInspiration: "Photos & Inspiration"
        }
    }

    var gallerySymbol: String {
        switch self {
        case .clockDate: "clock"
        case .worldClock: "globe.americas"
        case .calendarAgenda: "calendar"
        case .weather: "cloud.sun"
        case .sunMoon: "moon.stars"
        case .focusTimer: "timer"
        case .countdown: "hourglass"
        case .notes: "note.text"
        case .tasks: "checklist"
        case .appLauncher: "square.grid.2x2"
        case .cpuMonitor: "cpu"
        case .memoryMonitor: "memorychip"
        case .networkMonitor: "network"
        case .storageMonitor: "internaldrive"
        case .batteryPower: "battery.75percent"
        case .developerStatus: "chevron.left.forwardslash.chevron.right"
        case .nowPlaying: "waveform"
        case .audioVisualiser: "waveform.path"
        case .photoFrame: "photo.on.rectangle"
        case .dailyInspiration: "quote.opening"
        }
    }

    var sizePresets: [StudioWidgetSize] {
        switch self {
        case .clockDate, .weather, .calendarAgenda, .sunMoon, .nowPlaying, .photoFrame:
            [.mini, .small, .medium, .large, .wide]
        case .worldClock, .developerStatus, .cpuMonitor, .memoryMonitor, .networkMonitor, .storageMonitor:
            [.small, .medium, .large, .wide]
        case .notes, .tasks, .dailyInspiration, .countdown, .focusTimer:
            [.small, .medium, .large, .tall]
        case .appLauncher, .batteryPower, .audioVisualiser:
            [.mini, .small, .medium, .wide]
        }
    }

    var galleryDescription: String {
        switch self {
        case .clockDate: "An expressive desktop clock with the date close at hand."
        case .worldClock: "Keep a few important time zones in view."
        case .calendarAgenda: "A clear month view with today highlighted."
        case .weather: "A local forecast with hourly and daily context."
        case .sunMoon: "Moon phase, daylight and solar times for a chosen place."
        case .focusTimer: "A persistent focus session with breaks and progress."
        case .countdown: "Count toward a date that matters to you."
        case .notes: "Local notes that stay on this Mac."
        case .tasks: "A simple, persistent checklist for the desktop."
        case .appLauncher: "A personal grid of applications you choose."
        case .cpuMonitor: "Live Mac-wide processor activity."
        case .memoryMonitor: "Memory use and pressure at a glance."
        case .networkMonitor: "Current transfer rates across active interfaces."
        case .storageMonitor: "Available capacity on the selected volume."
        case .batteryPower: "Battery and power state when supported by this Mac."
        case .developerStatus: "Branch and tracked changes for a selected repository."
        case .nowPlaying: "Apple Music or Spotify track, album artwork and playback controls."
        case .audioVisualiser: "A local microphone-level visual, started on demand."
        case .photoFrame: "A selected photograph framed for your desktop."
        case .dailyInspiration: "A saved thought or Studio-curated quotation."
        }
    }
}
