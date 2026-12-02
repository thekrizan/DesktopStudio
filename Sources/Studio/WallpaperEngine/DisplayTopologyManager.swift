import AppKit
import Combine
import CoreGraphics
import Foundation
import OSLog

struct StudioDisplay: Codable, Hashable, Identifiable, Sendable {
    let id: String
    let fingerprint: String
    let name: String
    let vendor: UInt32
    let model: UInt32
    let serial: UInt32
    let isBuiltIn: Bool
    let isPrimary: Bool
    let frameX: Double
    let frameY: Double
    let frameWidth: Double
    let frameHeight: Double
    let visibleX: Double
    let visibleY: Double
    let visibleWidth: Double
    let visibleHeight: Double
    let backingScale: Double
    let refreshRate: Double?

    var resolutionLabel: String { "\(Int(frameWidth * backingScale)) × \(Int(frameHeight * backingScale))" }

    @MainActor
    init?(screen: NSScreen) {
        guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else { return nil }
        let displayID = CGDirectDisplayID(number.uint32Value)
        guard let rawUUID = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else { return nil }
        id = CFUUIDCreateString(kCFAllocatorDefault, rawUUID) as String
        vendor = CGDisplayVendorNumber(displayID)
        model = CGDisplayModelNumber(displayID)
        serial = CGDisplaySerialNumber(displayID)
        isBuiltIn = CGDisplayIsBuiltin(displayID) != 0
        isPrimary = CGDisplayIsMain(displayID) != 0
        name = screen.localizedName
        let identity = serial == 0 ? "\(vendor):\(model):\(isBuiltIn):\(name)" : "\(vendor):\(model):\(serial)"
        fingerprint = identity.lowercased()
        frameX = screen.frame.origin.x
        frameY = screen.frame.origin.y
        frameWidth = screen.frame.width
        frameHeight = screen.frame.height
        visibleX = screen.visibleFrame.origin.x
        visibleY = screen.visibleFrame.origin.y
        visibleWidth = screen.visibleFrame.width
        visibleHeight = screen.visibleFrame.height
        backingScale = screen.backingScaleFactor
        if let mode = CGDisplayCopyDisplayMode(displayID) {
            let rate = mode.refreshRate
            refreshRate = rate > 0 ? rate : nil
        } else {
            refreshRate = nil
        }
    }
}

@MainActor
final class DisplayTopologyManager: ObservableObject {
    @Published private(set) var displays: [StudioDisplay] = []
    private var observer: NSObjectProtocol?
    private let logger = Logger(subsystem: "com.studio.desktop", category: "display-topology")

    init() {
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification,
                                                          object: nil,
                                                          queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
        refresh()
    }

    func shutdown() {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        observer = nil
    }

    func screen(for id: String) -> NSScreen? {
        NSScreen.screens.first { StudioDisplay(screen: $0)?.id == id }
    }

    func refresh() {
        let fresh = NSScreen.screens.compactMap(StudioDisplay.init(screen:))
        guard fresh != displays else { return }
        let oldIDs = Set(displays.map(\.id))
        let newIDs = Set(fresh.map(\.id))
        logger.info("Display topology changed (connected: \(newIDs.subtracting(oldIDs).count), disconnected: \(oldIDs.subtracting(newIDs).count))")
        displays = fresh
    }
}
