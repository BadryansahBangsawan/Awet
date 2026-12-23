import EventKit

/// The calendars of this Mac through EventKit. The store is opened by the first question, not before.
final class CalendarSource: AgendaSource, @unchecked Sendable {
    /// Only used on the queue.
    private var store = StoreAfterGrant { EKEventStore() }
    private let queue = DispatchQueue(label: "awet.calendar", qos: .userInitiated)

    func access() -> AgendaAccess {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .granted
        case .notDetermined: .notAsked
        default: .denied
        }
    }

    func ask() async -> AgendaAccess {
        await withCheckedContinuation { done in
            queue.async { [self] in
                store.current(isAllowed: false).requestFullAccessToEvents { granted, _ in done.resume(returning: granted ? .granted : .denied) }
            }
        }
    }

    func events(from: Date, to: Date) async -> [AgendaEvent] {
        await withCheckedContinuation { done in
            queue.async { [self] in
                let store = store.current(isAllowed: access() == .granted)
                let found = store.events(matching: store.predicateForEvents(withStart: from, end: to, calendars: nil))
                done.resume(returning: found.filter { $0.status != .canceled }.map(Self.event))
            }
        }
    }

    private static func event(_ event: EKEvent) -> AgendaEvent {
        let color = event.calendar?.color.usingColorSpace(.sRGB)
        return AgendaEvent(
            // A repeating event has one identifier for all its days.
            id: "\(event.calendarItemIdentifier)-\(event.startDate.timeIntervalSinceReferenceDate)",
            title: event.title.flatMap { $0.isEmpty ? nil : $0 } ?? "", start: event.startDate, end: event.endDate, isAllDay: event.isAllDay,
            color: color.map { [$0.redComponent, $0.greenComponent, $0.blueComponent] } ?? [0.6, 0.87, 0.89],
            link: MeetingLink.find(url: event.url, texts: [event.location, event.notes]))
    }

    func watch(_ changed: @escaping @Sendable () -> Void) -> AnyObject {
        // Any store: waiting for this one here would hold up the main thread.
        NoticeToken(.default, .EKEventStoreChanged, changed)
    }
}

/// A calendar store opened before the user said yes can stay empty for good, so a yes gets a new one.
struct StoreAfterGrant<Store> {
    let make: () -> Store
    private var store: Store?
    private var wasAllowed = false

    init(_ make: @escaping () -> Store) { self.make = make }

    mutating func current(isAllowed: Bool) -> Store {
        defer { wasAllowed = isAllowed }
        if let store, wasAllowed || !isAllowed { return store }
        let new = make()
        store = new
        return new
    }
}

/// Listens for one notification for as long as it lives.
final class NoticeToken {
    private let center: NotificationCenter
    private let observer: NSObjectProtocol

    init(_ center: NotificationCenter, _ name: Notification.Name, object: Any? = nil, _ run: @escaping @Sendable () -> Void) {
        self.center = center
        observer = center.addObserver(forName: name, object: object, queue: nil) { _ in run() }
    }
    deinit { center.removeObserver(observer) }
}
