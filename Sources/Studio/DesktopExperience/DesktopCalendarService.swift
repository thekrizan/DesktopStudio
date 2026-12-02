import Combine
import EventKit
import Foundation

struct DesktopCalendarEvent: Equatable, Identifiable, Sendable {
    var id: String
    var title: String
    var startsAt: Date
    var endsAt: Date
    var isAllDay: Bool
    var location: String?
}

enum DesktopCalendarState: Equatable, Sendable {
    case notConnected
    case requestingAccess
    case accessDenied
    case ready([DesktopCalendarEvent])
    case unavailable(String)
}

@MainActor
final class DesktopCalendarSampler: ObservableObject {
    @Published private(set) var state: DesktopCalendarState = .notConnected

    private let store = EKEventStore()
    private var clients = Set<UUID>()
    private var refreshTask: Task<Void, Never>?

    func acquire(_ widgetID: UUID) {
        clients.insert(widgetID)
        if hasFullEventAccess { refresh() }
        else { updateAuthorizationState() }
    }

    func release(_ widgetID: UUID) {
        clients.remove(widgetID)
        if clients.isEmpty { refreshTask?.cancel(); refreshTask = nil }
    }

    func stop() {
        clients.removeAll()
        refreshTask?.cancel()
        refreshTask = nil
    }

    func requestAccess() {
        guard state != .requestingAccess else { return }
        state = .requestingAccess
        Task { [weak self] in
            guard let self else { return }
            do {
                let granted: Bool
                if #available(macOS 14.0, *) {
                    granted = try await self.store.requestFullAccessToEvents()
                } else {
                    granted = try await self.store.requestAccess(to: .event)
                }
                guard granted else { self.state = .accessDenied; return }
                self.refresh()
                self.startRefreshLoop()
            } catch {
                self.state = .unavailable("Calendar access failed: \(error.localizedDescription)")
            }
        }
    }

    func refresh() {
        guard hasFullEventAccess else { updateAuthorizationState(); return }
        let start = Date.now
        guard let end = Calendar.current.date(byAdding: .day, value: 14, to: start) else {
            state = .unavailable("The upcoming calendar range could not be calculated.")
            return
        }
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        let events = store.events(matching: predicate)
            .filter { $0.endDate >= start }
            .sorted { $0.startDate < $1.startDate }
            .prefix(30)
            .map {
                DesktopCalendarEvent(id: $0.eventIdentifier ?? "\($0.calendarItemIdentifier)-\($0.startDate.timeIntervalSince1970)",
                                     title: $0.title?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false ? ($0.title ?? "Untitled event") : "Untitled event",
                                     startsAt: $0.startDate, endsAt: $0.endDate,
                                     isAllDay: $0.isAllDay, location: $0.location)
            }
        state = .ready(events)
        startRefreshLoop()
    }

    private var hasFullEventAccess: Bool {
        let status = EKEventStore.authorizationStatus(for: .event)
        if #available(macOS 14.0, *) { return status == .fullAccess }
        return status == .authorized
    }

    private func updateAuthorizationState() {
        let status = EKEventStore.authorizationStatus(for: .event)
        if #available(macOS 14.0, *) {
            switch status {
            case .denied, .restricted, .writeOnly: state = .accessDenied
            default: state = .notConnected
            }
        } else {
            switch status {
            case .denied, .restricted: state = .accessDenied
            default: state = .notConnected
            }
        }
    }

    private func startRefreshLoop() {
        guard refreshTask == nil, !clients.isEmpty else { return }
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(300)) } catch { break }
                guard let self, !self.clients.isEmpty else { break }
                self.refresh()
            }
            self?.refreshTask = nil
        }
    }
}
