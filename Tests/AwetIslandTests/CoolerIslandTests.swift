import AwetCore
import Foundation
import Observation
import Testing
@testable import AwetIsland

/// The demo cooler, counting who reads its chip.
@MainActor @Observable
final class CountingCooler: CoolerService {
    final class Token {
        private let release: @MainActor () -> Void
        init(_ release: @escaping @MainActor () -> Void) { self.release = release }
        deinit { MainActor.assumeIsolated { release() } }
    }

    var watchers = 0
    var unplugged = 0
    var modes: [CoolerMode] = []
    var link: CoolerLink = .connected
    var isKnown = true
    var mode: CoolerMode = .automatic
    var chip: ChipTemperature? = ChipTemperature(cpuC: 62, gpuC: 55)
    var reading: CoolerReading? = CoolerReading(date: Demo.now, plateC: 20, hotC: 41, rpm: 3900, watts: 14)
    var output: CoolerOutput = .level(2)
    var holds: [CoolerHold] = []
    var air = CoolerAir(source: .airConditioned, dewPointC: 18, roomC: 25, lowestPlateC: 20)
    var outsideDewPointC: Double?
    var currentPlace: CoolerPlace?
    var places: [CoolerPlace] = []
    var hasLocationPermission = true
    var rules = CoolerRules()
    var history: [CoolerSample] = []

    func watch() -> AnyObject {
        watchers += 1
        return Token { [weak self] in self?.watchers -= 1 }
    }
    func search() {}
    func setMode(_ mode: CoolerMode) { modes.append(mode) }
    func confirmUnplugged() { unplugged += 1 }
    func setRules(_ rules: CoolerRules) {}
    func setAir(_ air: CoolerPlace.Air?, wifi: String?) {}
    func requestLocationPermission() {}
    func openBluetoothSettings() {}
}

@MainActor
struct CoolerIslandTests {
    private let cooler = CountingCooler()

    private func model(isLive: Bool = false, _ set: (Preferences) -> Void = { _ in }) -> IslandModel {
        var services = Demo.services()
        services.cooler = cooler
        services.preferences = Preferences(defaults: MemoryDefaults())
        services.preferences.coolerFound()
        set(services.preferences)
        let notch = NotchGeometry(
            screen: CGRect(x: 0, y: 0, width: 1440, height: 900), safeTop: 32, left: CGRect(x: 0, y: 868, width: 630, height: 32),
            right: CGRect(x: 810, y: 868, width: 630, height: 32), menuBar: 32)
        return IslandModel(services: services, notch: notch, isLive: isLive)
    }

    // MARK: the page exists once a cooler is known

    @Test func withoutAKnownCoolerThereIsNoPage() {
        cooler.isKnown = false
        #expect(!model().pages.contains(.cooler))
        #expect(!IslandPage.offered(coolerKnown: false).contains(.cooler))
        #expect(IslandPage.offered(coolerKnown: true).contains(.cooler))
    }

    @Test func aKnownCoolerSwitchesThePageOnOnceAndThenTheChoiceStays() {
        let defaults = MemoryDefaults()
        let first = Preferences(defaults: defaults)
        #expect(!first.islandPages.contains(.cooler))
        first.coolerFound()
        #expect(first.islandPages.contains(.cooler))
        first.islandPages.remove(.cooler)
        first.coolerFound()
        let later = Preferences(defaults: defaults)
        later.coolerFound()
        #expect(!later.islandPages.contains(.cooler))
    }

    @Test func theChosenPageSurvivesARestart() {
        let defaults = MemoryDefaults()
        Preferences(defaults: defaults).coolerFound()
        #expect(Preferences(defaults: defaults).islandPages.contains(.cooler))
    }

    // MARK: states

    @Test func aWorkingCoolerShowsPlateAndDewPointAndEveryOtherStateSaysWhy() {
        func note(_ link: CoolerLink = .connected, _ mode: CoolerMode = .automatic, _ holds: [CoolerHold] = []) -> String? {
            CoolerIslandFacts.note(link: link, mode: mode, holds: holds)?.text
        }
        #expect(note() == nil)
        #expect(note(.connected, .automatic, [.dew]) == nil)
        #expect(note(.idle, .off) == "Pendinginnya dimatiin")
        #expect(note(.reconnecting) == "Lagi nyambungin pendinginnya")
        #expect(note(.idle) == "Lagi nyambungin pendinginnya")
        #expect(note(.searching) == "Lagi nyari")
        #expect(note(.notFound) == "Pendinginnya belum nyambung")
        #expect(note(.bluetoothOff) == "Bluetooth Mac lagi mati")
        #expect(note(.noPermission) == "Awet belum boleh pakai Bluetooth")
        #expect(note(.guardFailed) == "Pendinginnya nggak bisa diatur")
        #expect(note(.connected, .automatic, [.chipUnreadable]) == "Suhu chip nggak kebaca, kipas aja")
        for (link, mode) in [(CoolerLink.reconnecting, CoolerMode.automatic), (.idle, .off), (.guardFailed, .silent)] {
            #expect(note(link, mode, [.outOfReach]) == "Nggak kejangkau, cabut dayanya")
            #expect(CoolerIslandFacts.note(link: link, mode: mode, holds: [.outOfReach])?.asksUnplugged == true)
        }
    }

    @Test func degreesAreWholeAndAbsentIsADash() {
        #expect(CoolerIslandFacts.degrees(62.4) == "62°")
        #expect(CoolerIslandFacts.degrees(nil) == "–")
    }

    // MARK: the chip is read only while the page is open

    private func settle() async { for _ in 0..<5 { await Task.yield() } }

    @Test func theChipIsWatchedOnlyWhileThePageIsOpen() async {
        let island = model(isLive: true)
        await settle()
        #expect(cooler.watchers == 0)
        island.open(.page(.cooler))
        #expect(cooler.watchers == 1)
        island.close()
        #expect(cooler.watchers == 0)
        island.open(.page(.cooler))
        island.show(.page(.timer))
        #expect(cooler.watchers == 0)
        island.open(.page(.cooler))
        island.isAway = true
        island.stepAside()
        #expect(cooler.watchers == 0)
    }

    @Test func anIslandCoveredByAFullScreenAppStopsReading() {
        let island = model(isLive: true)
        island.open(.page(.cooler))
        island.isCovered = true
        #expect(cooler.watchers == 0)
    }

    // MARK: closed island

    private func live(_ set: (Preferences) -> Void = { _ in }) -> IslandModel {
        model { $0.islandRest = .live; set($0) }
    }

    @Test func aCoolingCoolerStandsBesideTheCameraAfterTimerAndSong() {
        let island = live()
        #expect(island.activity == .cooling(62))
        island.timer.start()
        #expect(island.activity == .timer)
    }

    @Test(arguments: [CoolerOutput.fanOnly, .off])
    func onlyALevelCounts(output: CoolerOutput) {
        cooler.output = output
        #expect(live().activity == nil)
    }

    @Test func nothingIsShownWithoutConnectionChipOrChoice() {
        cooler.link = .reconnecting
        #expect(live().activity == nil)
        cooler.link = .connected
        cooler.chip = nil
        #expect(live().activity == nil)
        cooler.chip = ChipTemperature(cpuC: 62)
        #expect(model().activity == nil)
        #expect(live { $0.islandPages.remove(.cooler) }.activity == nil)
    }

    @Test func theClosedIslandRedrawsOnlyForAWholeDegree() async {
        let island = live()
        final class Redraws: @unchecked Sendable { var count = 0 }
        let redraws = Redraws()
        func observe() {
            withObservationTracking { _ = island.activity } onChange: { redraws.count += 1 }
        }
        observe()
        cooler.chip = ChipTemperature(cpuC: 62.3)
        await settle()
        #expect(redraws.count == 0)
        cooler.chip = ChipTemperature(cpuC: 63)
        await settle()
        #expect(redraws.count == 1)
        #expect(island.activity == .cooling(63))
    }

    // MARK: news

    @Test func newsOfTheCoolerOpensTheRoomAlatAndTroubleComesFirst() {
        let island = model()
        var opened: [String] = []
        island.openMainWindow = { opened.append($0) }
        let dew = News.cooler(CoolerNews(id: "dew", title: "a", icon: .droplets))
        let failed = News.cooler(CoolerNews(id: "guardFailed", title: "b", detail: "c", icon: .triangleAlert, isTrouble: true))
        #expect(failed.rank < dew.rank)
        #expect(dew.title == "a")
        island.follow(dew)
        island.openEntry(failed)
        #expect(opened == ["tools", "tools"])
    }
}
