import AppKit
import EventKit

struct CalendarEvent: Identifiable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    let color: NSColor

    var timeText: String {
        let now = Date()
        let cal = Calendar.current
        if isAllDay { return cal.isDateInToday(start) || start < now ? "All day" : "Tomorrow · All day" }
        let time = start.formatted(date: .omitted, time: .shortened)
        if start <= now { return "Now · until \(end.formatted(date: .omitted, time: .shortened))" }
        let minutes = Int(start.timeIntervalSince(now) / 60)
        if minutes < 60 { return "In \(max(minutes, 1)) min · \(time)" }
        if cal.isDateInToday(start) { return time }
        if cal.isDateInTomorrow(start) { return "Tomorrow · \(time)" }
        return start.formatted(.dateTime.weekday(.abbreviated).hour().minute())
    }

    var isSoon: Bool {
        !isAllDay && start > Date() && start.timeIntervalSinceNow < 15 * 60
    }
}

@MainActor
final class CalendarStore: ObservableObject {
    enum Access { case unknown, granted, denied }

    @Published private(set) var events: [CalendarEvent] = []
    @Published private(set) var access: Access = .unknown
    private let store = EKEventStore()
    private var timer: Timer?

    init() {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess:
            access = .granted
            reload()
        case .notDetermined:
            access = .unknown
        default:
            access = .denied
        }
        NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        }
    }

    func requestAccess() {
        store.requestFullAccessToEvents { [weak self] granted, _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    self?.access = granted ? .granted : .denied
                    if granted { self?.reload() }
                }
            }
        }
    }

    func reload() {
        guard access == .granted else { return }
        let now = Date()
        let cal = Calendar.current
        guard let end = cal.date(byAdding: .day, value: 2, to: cal.startOfDay(for: now)) else { return }
        let predicate = store.predicateForEvents(withStart: now, end: end, calendars: nil)
        events = store.events(matching: predicate)
            .filter { $0.endDate > now }
            .sorted { $0.startDate < $1.startDate }
            .prefix(6)
            .map {
                CalendarEvent(id: "\($0.eventIdentifier ?? UUID().uuidString)-\($0.startDate.timeIntervalSince1970)",
                              title: $0.title ?? "Untitled",
                              start: $0.startDate,
                              end: $0.endDate,
                              isAllDay: $0.isAllDay,
                              color: $0.calendar?.color ?? .systemBlue)
            }
    }
}
