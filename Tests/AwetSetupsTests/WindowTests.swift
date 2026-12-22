import AwetCore
import CoreGraphics
import Testing
@testable import AwetSetups

struct WindowTests {
    let laptop = FakeMac.screen("laptop", CGRect(x: 0, y: 0, width: 1440, height: 900), main: true, builtIn: true)
    /// Left of the laptop and higher, so its points are negative.
    let desk = FakeMac.screen("meja", CGRect(x: -2560, y: -300, width: 2560, height: 1440))
    let editor = AppReference(bundleID: "test.editor", name: "Editor")

    func place(_ display: String, _ frame: CGRect, title: String? = nil) -> WindowPlace { WindowPlace(app: editor, title: title, displayID: display, frame: frame) }
    func layout(_ displays: [String], _ places: [WindowPlace]) -> WindowLayout {
        WindowLayout(displays: displays.map { DisplayReference(id: $0, name: $0) }, places: places)
    }
    func restore(_ mac: FakeMac, _ layouts: [WindowLayout]) async -> SetupReport.Windows {
        await WindowPlacer(windows: mac, survey: mac, clock: mac).restore(layouts, running: [RunningApp(pid: 100, app: editor)])
    }

    @Test func `windows on two displays come back where they were`() async {
        let mac = FakeMac()
        mac.screens = [laptop, desk]
        let before = [("a", CGRect(x: 50, y: 60, width: 700, height: 500)), ("b", CGRect(x: -2000, y: -100, width: 1500, height: 1000))]
        mac.frames[100] = before
        let saved = await WindowPlacer(windows: mac, survey: mac, clock: mac).capture([RunningApp(pid: 100, app: editor)])
        #expect(saved.places.map(\.displayID) == ["laptop", "meja"])
        #expect(saved.places[1].frame == CGRect(x: 560, y: 200, width: 1500, height: 1000))
        // Other order, other places.
        mac.frames[100] = [("b", CGRect(x: 0, y: 30, width: 200, height: 200)), ("a", CGRect(x: 5, y: 35, width: 200, height: 200))]
        #expect(await restore(mac, [saved]) == .placed(2, of: 2))
        #expect(mac.frames[100]?.first { $0.title == "a" }?.frame == before[0].1)
        #expect(mac.frames[100]?.first { $0.title == "b" }?.frame == before[1].1)
        // The display now stands on the other side of the laptop.
        mac.screens[1].frame.origin = CGPoint(x: 1440, y: 0)
        #expect(await restore(mac, [saved]) == .placed(2, of: 2))
        #expect(mac.frames[100]?.first { $0.title == "b" }?.frame.origin == CGPoint(x: 2000, y: 200))
    }

    @Test func `a missing display puts its windows on the main one, whole and below the menu bar`() async {
        let mac = FakeMac()
        mac.screens = [laptop]
        mac.frames[100] = [("a", .zero)]
        #expect(await restore(mac, [layout(["laptop", "meja"], [place("meja", CGRect(x: 1800, y: 0, width: 2000, height: 700))])]) == .placed(1, of: 1))
        #expect(mac.frames[100]?[0].frame == CGRect(x: 0, y: 25, width: 1440, height: 700))
    }

    @Test func `the layout for the displays connected now is used`() {
        let alone = layout(["laptop"], [place("laptop", CGRect(x: 1, y: 30, width: 300, height: 300))])
        let both = layout(["laptop", "meja"], [place("meja", CGRect(x: 2, y: 30, width: 300, height: 300))])
        #expect(WindowMath.best(of: [both, alone], for: [laptop]) == alone)
        #expect(WindowMath.best(of: [both, alone], for: [desk, laptop]) == both)
        #expect(WindowMath.best(of: [both], for: [laptop]) == both)
        #expect(WindowMath.best(of: [layout(["laptop"], [])], for: [laptop]) == nil)
    }

    @Test func `within two points counts as there, more does not`() {
        let frame = CGRect(x: 10, y: 10, width: 100, height: 100)
        #expect(WindowMath.isThere(frame, CGRect(x: 12, y: 8, width: 102, height: 98)))
        #expect(!WindowMath.isThere(frame, CGRect(x: 12.5, y: 10, width: 100, height: 100)))
        #expect(!WindowMath.isThere(frame, CGRect(x: 10, y: 10, width: 100, height: 97)))
    }

    @Test func `titles decide first, then the order`() {
        let windows = ["satu", "dua", "tiga"].map { WindowInfo(title: $0, frame: .zero) }
        let pairs = WindowMath.pair([place("l", .zero, title: "hilang"), place("l", .zero, title: "satu"), place("l", .zero)], with: windows)
        #expect(pairs.map(\.1.title) == ["dua", "satu", "tiga"])
    }
}
