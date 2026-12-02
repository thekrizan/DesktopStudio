import SwiftUI
import ServiceManagement

@MainActor
final class StudioNavigationState: ObservableObject {
    @Published var section: StudioSection = .discover
}

@MainActor
final class StudioLoginItemController: ObservableObject {
    @Published private(set) var isEnabled = false
    @Published private(set) var errorMessage: String?

    init() { refresh() }

    func refresh() {
        isEnabled = SMAppService.mainApp.status == .enabled
    }

    func setEnabled(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() }
            else { try SMAppService.mainApp.unregister() }
            errorMessage = nil
            refresh()
        } catch {
            errorMessage = "Studio couldn’t update the login item: \(error.localizedDescription)"
            refresh()
        }
    }
}

struct StudioMenuBarMark: View {
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .stroke(.primary.opacity(0.8), lineWidth: 1)
            Text("S")
                .font(.system(size: 13, weight: .regular, design: .serif))
                .offset(y: -0.5)
        }
        .frame(width: 16, height: 16)
        .accessibilityLabel("Studio")
    }
}

extension View {
    /// Liquid Glass is reserved for transient controls. Older macOS releases get a
    /// material, hairline and restrained shadow with matching geometry.
    @ViewBuilder
    func studioControlGlass(cornerRadius: CGFloat = 14) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self
                .background(.regularMaterial, in: shape)
                .overlay(shape.strokeBorder(.primary.opacity(0.10), lineWidth: 0.8))
                .shadow(color: .black.opacity(0.12), radius: 16, y: 6)
        }
    }
}
