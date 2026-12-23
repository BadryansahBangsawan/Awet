import AwetCore
import Foundation
import Testing
@testable import AwetIsland

final class FakeAgenda: AgendaSource, @unchecked Sendable {
    var answer: AgendaAccess
    var afterAsking: AgendaAccess = .granted
    var list: [AgendaEvent] = []
    private(set) var asked = 0, reads = 0
    private(set) weak var token: AnyObject?
    var changed: (@Sendable () -> Void)?

    init(_ answer: AgendaAccess = .granted) { self.answer = answer }
    func access() -> AgendaAccess { answer }
    func ask() async -> AgendaAccess {
        asked += 1
        return afterAsking
    }
    func events(from: Date, to: Date) async -> [AgendaEvent] {
        reads += 1
        return list
    }
    func watch(_ changed: @escaping @Sendable () -> Void) -> AnyObject {
        self.changed = changed
        let made = NSObject()
        token = made
        return made
    }
}

@MainActor
func until(_ done: @MainActor () -> Bool) async {
    for _ in 0..<400 where !done() { try? await Task.sleep(for: .milliseconds(5)) }
}

@MainActor
struct AgendaTests {
    /// A store opened before the user said yes can stay empty.
    @Test func aYesGetsANewStore() {
        var made = 0
        var store = StoreAfterGrant { made += 1; return made }
        #expect(store.current(isAllowed: false) == 1 && store.current(isAllowed: false) == 1)
        #expect(store.current(isAllowed: true) == 2 && store.current(isAllowed: true) == 2)
        #expect(store.current(isAllowed: false) == 2 && store.current(isAllowed: true) == 3)
    }

    private func event(_ id: String, _ hours: Double, long: Double = 1, day: Bool = false) -> AgendaEvent {
        AgendaEvent(id: id, title: id, start: Demo.now + hours * 3600, end: Demo.now + (hours + long) * 3600, isAllDay: day)
    }

    @Test func asksOnlyWhenTheButtonIsPressed() async {
        let source = FakeAgenda(.notAsked), agenda = AgendaModel(source: source)
        agenda.start()
        #expect(agenda.state == .needsPermission)
        #expect(source.asked == 0 && source.reads == 0 && !agenda.isListening)
        agenda.ask()
        await until { agenda.state == .ready([]) }
        #expect(agenda.state == .ready([]))
        #expect(source.asked == 1)
    }

    @Test func aNoIsShownWithTheWayBack() async {
        let source = FakeAgenda(.notAsked)
        source.afterAsking = .denied
        let agenda = AgendaModel(source: source)
        agenda.start()
        agenda.ask()
        await until { agenda.state == .denied }
        #expect(agenda.state == .denied)
        var opened: [URL] = []
        agenda.open = { opened.append($0) }
        agenda.openPrivacySettings()
        #expect(opened.first?.absoluteString.contains("Privacy_Calendars") == true)
    }

    @Test func aPageClosedWhileMacOSAsksStaysUnloaded() async {
        let source = FakeAgenda(.notAsked), agenda = AgendaModel(source: source)
        agenda.start()
        agenda.ask()
        agenda.stop()
        await until { source.asked == 1 }
        try? await Task.sleep(for: .milliseconds(20))
        #expect(!agenda.isListening)
        #expect(source.reads == 0)
    }

    @Test func followsChangesUntilItStops() async {
        let source = FakeAgenda(), agenda = AgendaModel(source: source)
        agenda.start()
        await until { source.reads == 1 }
        source.list = [event("b", 2), event("a", 1)]
        source.changed?()
        await until { agenda.state != .ready([]) && source.reads == 2 }
        #expect(agenda.state == .ready([event("a", 1), event("b", 2)]))
        agenda.stop()
        #expect(source.token == nil)
        source.changed?()
        try? await Task.sleep(for: .milliseconds(20))
        #expect(source.reads == 2)
    }

    @Test func whatIsOverIsGoneAndAllDayComesLast() {
        let events = [event("besok", 20), event("seharian", -13, long: 24, day: true), event("lewat", -2), event("nanti", 1), event("jalan", -0.5)]
        #expect(AgendaModel.ahead(events, at: Demo.now).map(\.id) == ["jalan", "nanti", "seharian", "besok"])
    }

    @Test(arguments: [
        ("Gabung: https://us02web.zoom.us/j/123?pwd=x", "https://us02web.zoom.us/j/123?pwd=x"),
        ("https://teams.microsoft.com/l/meetup-join/1", "https://teams.microsoft.com/l/meetup-join/1"),
    ])
    func findsTheRoom(text: String, link: String) {
        #expect(MeetingLink.find(url: URL(string: "https://example.com/info"), texts: [nil, text])?.absoluteString == link)
    }

    @Test(arguments: ["http://zoom.us/j/1", "https://zoom.us.evil.com/j/1", "https://evilzoom.us/j/1", "https://zoom.us", "file:///Applications", "di ruang 2"])
    func neverOpensAStrayAddress(text: String) { #expect(MeetingLink.find(url: URL(string: text), texts: [text]) == nil) }
}
