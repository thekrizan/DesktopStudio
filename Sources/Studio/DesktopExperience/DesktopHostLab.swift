import AppKit
import SwiftUI
import CoreGraphics

@MainActor
private final class DesktopHostLabSampleState: ObservableObject {
    @Published private(set) var count = 0

    func increment() { count += 1 }
}

/// A deliberately isolated native-window experiment for evaluating desktop widget hosts.
/// It is not the production widget runtime and does not interact with DesktopEngine.
@MainActor
final class DesktopHostLabController: ObservableObject {
    enum Strategy: String, CaseIterable, Identifiable {
        case perWidget = "Per-widget windows"
        case composite = "Composite per display"
        var id: String { rawValue }
    }

    enum Interaction: String, CaseIterable, Identifiable {
        case interactive = "Interactive"
        case clickThrough = "Click-through"
        case locked = "Locked"
        case editing = "Editing"
        var id: String { rawValue }
    }

    enum LevelProbe: String, CaseIterable, Identifiable {
        case desktopCandidate = "Desktop candidate"
        case normal = "Normal window (frame probe)"
        var id: String { rawValue }
    }

    @Published var strategy: Strategy = .perWidget { didSet { rebuildIfVisible() } }
    @Published var interaction: Interaction = .interactive { didSet { updateInteraction() } }
    @Published var levelProbe: LevelProbe = .desktopCandidate { didSet { rebuildIfVisible() } }
    @Published private(set) var isVisible = false
    @Published private(set) var windowCount = 0
    @Published private(set) var visibleWindowCount = 0
    @Published private(set) var status = "Host hidden"
    @Published private(set) var screenSummary = ""

    private var windows: [NSWindow] = []
    private var screenObserver: NSObjectProtocol?
    private let sampleState = DesktopHostLabSampleState()
    private let sampleLevel = Int(CGWindowLevelForKey(.desktopIconWindow)) + 1

    var levelDescription: String {
        levelProbe == .normal ? "NSWindow.Level.normal (solid frame probe)" : "desktopIconWindow + 1 (\(sampleLevel))"
    }

    func toggleVisibility() {
        isVisible ? hide() : show()
    }

    func show() {
        guard !isVisible else { return }
        isVisible = true
        rebuild()
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.rebuildIfVisible() }
        }
    }

    func hide() {
        guard isVisible || !windows.isEmpty else { return }
        isVisible = false
        for window in windows {
            window.orderOut(nil)
            window.contentView = nil
            window.close()
        }
        windows.removeAll()
        windowCount = 0
        visibleWindowCount = 0
        if let screenObserver { NotificationCenter.default.removeObserver(screenObserver) }
        screenObserver = nil
        status = "Host hidden; all lab windows closed"
    }

    private func rebuildIfVisible() {
        guard isVisible else { return }
        rebuild()
    }

    private func rebuild() {
        closeWindows()
        let screens = NSScreen.screens
        screenSummary = screens.enumerated().map { index, screen in
            let frame = screen.frame
            return "\(index + 1): \(Int(frame.width))×\(Int(frame.height)) @ \(Int(frame.minX)),\(Int(frame.minY))"
        }.joined(separator: " · ")
        guard !screens.isEmpty else {
            status = "No screens available"
            return
        }

        switch strategy {
        case .perWidget:
            for (screenIndex, screen) in screens.enumerated() {
                for widgetIndex in 0..<2 {
                    let size = NSSize(width: 250, height: 114)
                    let origin = NSPoint(x: screen.frame.maxX - 288 - CGFloat(widgetIndex) * 270,
                                         y: screen.frame.maxY - 170)
                    let panel = makeSurfaceWindow(frame: NSRect(origin: origin, size: size), screen: screen)
                    if levelProbe == .normal {
                        panel.contentView = DesktopFrameProbeView(size: size, markerFrames: [NSRect(origin: .zero, size: size)],
                                                                  label: "AppKit frame probe · display \(screenIndex + 1)")
                    } else {
                        panel.contentView = NSHostingView(rootView: LabWidgetView(
                            title: widgetIndex == 0 ? "Clock surface" : "Focus surface",
                            subtitle: "Independent native window · display \(screenIndex + 1)",
                            sampleState: sampleState
                        ))
                    }
                    windows.append(panel)
                }
            }
        case .composite:
            for (screenIndex, screen) in screens.enumerated() {
                let panel = makeSurfaceWindow(frame: screen.frame, screen: screen)
                let size = screen.frame.size
                if levelProbe == .normal {
                    let width: CGFloat = 258
                    let height: CGFloat = 122
                    let markerFrames = [
                        NSRect(x: max(12, size.width - width - 12), y: size.height - 92 - height / 2, width: width, height: height),
                        NSRect(x: max(12, size.width - 425 - width / 2), y: size.height - 92 - height / 2, width: width, height: height)
                    ]
                    panel.contentView = DesktopFrameProbeView(size: size, markerFrames: markerFrames,
                                                              label: "AppKit composite frame probe · display \(screenIndex + 1)")
                } else {
                    panel.contentView = NSHostingView(rootView: CompositeLabView(
                        size: size,
                        displayIndex: screenIndex,
                        sampleState: sampleState
                    ))
                }
                windows.append(panel)
            }
        }
        windowCount = windows.count
        windows.forEach { $0.orderFrontRegardless() }
        visibleWindowCount = windows.filter(\.isVisible).count
        status = "Showing \(windowCount) \(windowCount == 1 ? "window" : "windows") · \(strategy.rawValue)"
        updateInteraction()
    }

    private func makeSurfaceWindow(frame: NSRect, screen: NSScreen) -> NSWindow {
        let panel = NSWindow(
            contentRect: frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false,
            screen: screen
        )
        panel.level = levelProbe == .normal ? .normal : NSWindow.Level(rawValue: sampleLevel)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.isReleasedWhenClosed = false
        panel.isMovableByWindowBackground = interaction == .editing
        panel.ignoresMouseEvents = interaction == .clickThrough || interaction == .locked
        return panel
    }

    private func updateInteraction() {
        for panel in windows {
            panel.ignoresMouseEvents = interaction == .clickThrough || interaction == .locked
            panel.isMovableByWindowBackground = interaction == .editing
        }
        if isVisible {
            status = "Showing \(windowCount) \(windowCount == 1 ? "window" : "windows") · \(interaction.rawValue)"
        }
    }

    private func closeWindows() {
        for window in windows {
            window.orderOut(nil)
            window.contentView = nil
            window.close()
        }
        windows.removeAll()
        windowCount = 0
        visibleWindowCount = 0
    }
}

struct DesktopHostLabView: View {
    @StateObject private var host = DesktopHostLabController()
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Desktop Host Lab").font(.largeTitle.weight(.semibold))
                    Text("Isolated window-layer experiment. This does not change your wallpaper.")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button(host.isVisible ? "Hide test widgets" : "Show test widgets") { host.toggleVisibility() }
                    .buttonStyle(.borderedProminent)
            }

            Form {
                Picker("Window strategy", selection: $host.strategy) {
                    ForEach(DesktopHostLabController.Strategy.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("Interaction", selection: $host.interaction) {
                    ForEach(DesktopHostLabController.Interaction.allCases) { Text($0.rawValue).tag($0) }
                }
                Picker("Z-order probe", selection: $host.levelProbe) {
                    ForEach(DesktopHostLabController.LevelProbe.allCases) { Text($0.rawValue).tag($0) }
                }
                LabeledContent("Sample level", value: host.levelDescription)
                LabeledContent("Open lab windows", value: "\(host.windowCount)")
                LabeledContent("Ordered onscreen (NSWindow.isVisible)", value: "\(host.visibleWindowCount)")
                LabeledContent("NSScreen bounds", value: host.screenSummary.isEmpty ? "Not enumerated" : host.screenSummary)
                LabeledContent("Status", value: host.status)
            }
            .formStyle(.grouped)

            if #available(macOS 15.0, *) {
                Button("Open public SwiftUI desktop-level probe") {
                    openWindow(id: "desktop-level-probe")
                }
                .buttonStyle(.bordered)
                Text("This separate surface uses SwiftUI WindowLevel.desktop. It is a platform API probe, not a production widget host.")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Label("The public SwiftUI desktop window level requires macOS 15 or later.", systemImage: "info.circle")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Label("Interactive accepts clicks. Click-through and Locked ignore mouse events for the entire native window. Editing allows dragging the panel background.", systemImage: "info.circle")
                .font(.callout).foregroundStyle(.secondary)
            Text("Normal window mode paints solid pink panel frames to isolate frame/order from the hosted SwiftUI surface. Compare Finder desktop-icon clicks in both strategies. A composite panel covers the full display bounds, so window-level click-through may be necessary to keep desktop interaction available.")
                .font(.callout).foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(28)
        .frame(minWidth: 650, minHeight: 420)
        .onDisappear { host.hide() }
    }
}

@MainActor
struct DesktopLevelProbeView: View {
    @State private var activationCount = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Desktop surface").font(.system(size: 21, weight: .medium, design: .serif))
                Spacer()
                Image(systemName: "display.2").foregroundStyle(.secondary)
            }
            TimelineView(.periodic(from: .now, by: 60)) { context in
                VStack(alignment: .leading, spacing: 3) {
                    Text(context.date, format: .dateTime.weekday(.wide).month(.abbreviated).day())
                        .font(.caption).foregroundStyle(.secondary)
                    Text(context.date, style: .time)
                        .font(.system(size: 34, weight: .light, design: .rounded)).monospacedDigit()
                }
            }
            HStack {
                Text("Public SwiftUI desktop level").font(.caption2).foregroundStyle(.tertiary)
                Spacer()
                Button("Tap \(activationCount)") { activationCount += 1 }.controlSize(.small)
            }
        }
        .padding(18)
        .frame(width: 340, height: 210)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).stroke(.white.opacity(0.22)))
    }
}

@MainActor
private struct LabWidgetView: View {
    let title: String
    let subtitle: String
    @ObservedObject var sampleState: DesktopHostLabSampleState

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 25, weight: .medium, design: .rounded))
            Text(Date.now, format: .dateTime.hour().minute()).font(.system(size: 16, weight: .medium, design: .monospaced))
            HStack {
                Text(subtitle).lineLimit(1).minimumScaleFactor(0.75)
                Spacer(minLength: 4)
                Button("Tap \(sampleState.count)") { sampleState.increment() }.controlSize(.small)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(.white.opacity(0.28)))
        .padding(4)
    }
}

@MainActor
private struct CompositeLabView: View {
    let size: CGSize
    let displayIndex: Int
    @ObservedObject var sampleState: DesktopHostLabSampleState

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.clear
            LabWidgetView(
                title: "Clock surface",
                subtitle: "Composite host · display \(displayIndex + 1)",
                sampleState: sampleState
            )
            .frame(width: 258, height: 122)
            .position(x: max(140, size.width - 145), y: 92)

            LabWidgetView(
                title: "Focus surface",
                subtitle: "Same display window",
                sampleState: sampleState
            )
            .frame(width: 258, height: 122)
            .position(x: max(410, size.width - 425), y: 92)
        }
        .frame(width: size.width, height: size.height)
        .background(Color.clear)
    }
}

/// Native AppKit-only diagnostic surface to separate window placement from SwiftUI hosting.
private final class DesktopFrameProbeView: NSView {
    init(size: CGSize, markerFrames: [NSRect], label: String) {
        super.init(frame: NSRect(origin: .zero, size: size))
        wantsLayer = true
        layer?.backgroundColor = NSColor.clear.cgColor
        for (index, frame) in markerFrames.enumerated() {
            let marker = NSView(frame: frame)
            marker.wantsLayer = true
            marker.layer?.backgroundColor = NSColor.systemPink.cgColor
            marker.layer?.cornerRadius = 14
            let text = NSTextField(labelWithString: "\(label) · \(index + 1)")
            text.textColor = .white
            text.alignment = .center
            text.font = .systemFont(ofSize: 12, weight: .semibold)
            text.frame = marker.bounds.insetBy(dx: 6, dy: 6)
            marker.addSubview(text)
            addSubview(marker)
        }
    }

    required init?(coder: NSCoder) { nil }
}
