import AwetCore
import CoreGraphics
import Foundation
import Testing
@testable import AwetIsland

private let laptop = NotchGeometry(
    screen: CGRect(x: 0, y: 0, width: 1470, height: 956), safeTop: 32, left: CGRect(x: 0, y: 924, width: 645, height: 32),
    right: CGRect(x: 825, y: 924, width: 645, height: 32), menuBar: 33)

@MainActor
private func model(_ change: (DemoAgents, Preferences) -> Void = { _, _ in }) -> IslandModel {
    let agents = DemoAgents()
    var services = Demo.services(agents: agents)
    let defaults = MemoryDefaults()
    services.preferences = Preferences(defaults: defaults)
    change(agents, services.preferences)
    return IslandModel(services: services, notch: laptop, isLive: false)
}

struct NotchTests {
    @Test func hangsFromTheRealNotch() {
        #expect(laptop.isReal)
        #expect(laptop.notch == CGRect(x: 645, y: 924, width: 180, height: 32))
        #expect(laptop.frame(CGSize(width: 580, height: 290)) == CGRect(x: 445, y: 666, width: 580, height: 290))
    }

    @Test func aMacWithoutNotchGetsADrawnOneOnItsOwnScreen() {
        let screen = CGRect(x: -1920, y: 200, width: 1920, height: 1080)
        let drawn = NotchGeometry(screen: screen, safeTop: 0, left: nil, right: nil, menuBar: 24)
        #expect(!drawn.isReal)
        #expect(drawn.notch.midX == -960)
        #expect(drawn.notch.maxY == 1280)
        #expect(screen.contains(drawn.frame(CGSize(width: 580, height: 290))))
    }

    @Test func everyPageLeavesRoomForItsTabsBesideTheCamera() {
        // Setup, music, all and settings stand right of the camera.
        let needed: CGFloat = 16 + 4 * 38 + 3 * 5
        for tab in IslandPage.allCases.map(IslandTab.page) + [.all] {
            let look = IslandLook.of(.open(tab), notch: laptop.notch, isReal: true, pages: IslandPage.allCases)
            let side: CGFloat = (look.size.width - laptop.notch.width) / 2
            #expect(side >= needed, "\(tab)")
        }
    }

    @Test func aFullScreenAppHidesItInTheNotch() {
        let look = IslandLook.of(.hidden, notch: laptop.notch, isReal: true)
        #expect(look.size == laptop.notch.size)
        #expect(IslandLook.of(.hidden, notch: laptop.notch, isReal: false).size.height == 0)
    }
}

struct SwipeTests {
    @Test func oneSwipeIsOneStepHoweverLong() {
        var reader = SwipeReader()
        let act6 = reader.read(dx: 0, dy: 0, phase: .began)
        #expect(act6 == nil)
        let act7 = reader.read(dx: -30, dy: 2, phase: .moved)
        #expect(act7 == nil)
        let act8 = reader.read(dx: -30, dy: 2, phase: .moved)
        #expect(act8 == .next)
        let act9 = reader.read(dx: -300, dy: 0, phase: .moved)
        #expect(act9 == nil)
        let act10 = reader.read(dx: 0, dy: 0, phase: .ended)
        #expect(act10 == nil)
        let act11 = reader.read(dx: 40, dy: 0, phase: .began)
        #expect(act11 == .previous)
    }

    @Test func downOpensAndADiagonalDoesNothing() {
        var reader = SwipeReader()
        let act12 = reader.read(dx: 5, dy: 50, phase: .began)
        #expect(act12 == .down)
        let act13 = reader.read(dx: 50, dy: 48, phase: .began)
        #expect(act13 == nil)
    }
}

@MainActor
struct IslandModelTests {
    @Test func opensTurnsPagesAndCloses() {
        let island = model()
        island.step(.down)
        #expect(island.stage == .open(.page(.agent)))
        island.step(.previous)
        #expect(island.stage == .open(.page(.agent)))
        island.step(.next)
        #expect(island.stage == .open(.page(.monitor)))
        island.step(.up)
        #expect(island.stage == .closed)
        island.open()
        #expect(island.stage == .open(.page(.monitor)))
    }

    @Test func aPageThatIsOffIsNowhere() {
        let island = model { $1.islandPages = [.battery] }
        #expect(island.pages == [.battery])
        island.show(.page(.agent))
        #expect(island.stage == .closed)
        island.open()
        #expect(island.stage == .open(.page(.battery)))
        island.step(.next)
        #expect(island.stage == .open(.all))
    }

    @Test func turningAPageOffWhileItIsOpenLeavesIt() {
        let island = model()
        island.open(.page(.battery))
        island.services.preferences.islandPages = [.timer]
        island.update(island.facts, mood: .relaxed, news: [])
        #expect(island.stage == .open(.page(.timer)))
    }

    @Test func newsGrowsTheIslandAndGoesWhenItsReasonGoes() {
        let island = model()
        let waiting = island.facts.waiting
        island.update(island.facts, mood: .needsYou, news: waiting.map(News.needsYou))
        #expect(island.stage == waiting.first.map { .news(.needsYou($0)) })
        var answered = island.facts
        answered.sessions.removeAll { $0.state == .needsYou }
        island.update(answered, mood: .working, news: [])
        #expect(island.stage == .closed)
    }

    @Test func urgentNewsGoesFirstAndTheRestWaits() {
        let island = model()
        island.announce([.quotaLow(.codex, remaining: 0.1, resetsAt: nil)])
        island.announce([.timerDone(minutes: 5)])
        #expect(island.stage == .news(.timerDone(minutes: 5)))
        island.dismissNews()
        #expect(island.stage == .news(.quotaLow(.codex, remaining: 0.1, resetsAt: nil)))
        island.dismissNews()
        #expect(island.stage == .closed)
    }

    @Test func newsNeverClosesAnOpenPage() {
        let island = model()
        island.open(.page(.battery))
        island.announce([.timerDone(minutes: 5)])
        #expect(island.stage == .open(.page(.battery)))
    }

    @Test func hoverHintsAndAFullScreenAppHides() {
        let island = model()
        island.hover(true)
        #expect(island.stage == .hint)
        island.hover(false)
        #expect(island.stage == .closed)
        island.isCovered = true
        #expect(island.stage == .hidden)
        island.isCovered = false
        #expect(island.stage == .closed)
    }

    @Test func everyPageIsBuiltOnce() {
        #expect(IslandModel.built.count == Set(IslandModel.built).count)
        #expect(Set(IslandModel.built) == Set(IslandPage.allCases))
    }
}

@MainActor
struct TimerTests {
    @Test func pausesAndGoesOnWhereItStopped() {
        let timer = TimerModel()
        var now = Date(timeIntervalSinceReferenceDate: 0)
        timer.now = { now }
        timer.minutes = 10
        timer.start()
        now += 240
        #expect(timer.left(at: now) == 360)
        timer.pause()
        now += 1000
        #expect(timer.left(at: now) == 360)
        timer.start()
        #expect(timer.left(at: now) == 360)
        #expect(timer.length == 600)
        timer.reset()
        #expect(!timer.isActive)
    }

    @Test func minutesStayInRange() {
        let timer = TimerModel()
        timer.change(by: -100)
        #expect(timer.minutes == 1)
        timer.change(by: 1000)
        #expect(timer.minutes == 180)
    }
}

@MainActor
struct MonitorPageTests {
    @Test func memoryIsCountedTheWayMacOSCountsIt() {
        let mac = SystemVitals(cpu: 0.2, memoryUsedBytes: 12 << 30, memoryTotalBytes: 16 << 30)
        #expect(MonitorPage.memory(mac) == Fmt.number(12, digits: 1))
    }
}
