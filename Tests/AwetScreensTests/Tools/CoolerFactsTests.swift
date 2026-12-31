import AwetCore
import Foundation
import Testing
@testable import AwetScreens

/// What the Pendingin page says for each state of the cooler.
@MainActor
struct CoolerFactsTests {
    @Test func onlyAConnectedCoolerOrAKnownOneSwitchedOffShowsThePage() {
        #expect(CoolerFacts.screen(link: .connected, isKnown: true, mode: .automatic) == .page)
        #expect(CoolerFacts.screen(link: .idle, isKnown: true, mode: .off) == .page)
        #expect(CoolerFacts.screen(link: .idle, isKnown: false, mode: .automatic) == .notFound)
        #expect(CoolerFacts.screen(link: .idle, isKnown: false, mode: .off) == .notFound)
        #expect(CoolerFacts.screen(link: .notFound, isKnown: true, mode: .automatic) == .notFound)
        #expect(CoolerFacts.screen(link: .searching, isKnown: false, mode: .automatic) == .searching)
        #expect(CoolerFacts.screen(link: .bluetoothOff, isKnown: true, mode: .automatic) == .bluetoothOff)
        #expect(CoolerFacts.screen(link: .noPermission, isKnown: false, mode: .automatic) == .noPermission)
        // A known cooler that is only lost keeps its page, so "Mati" can still be chosen.
        #expect(CoolerFacts.screen(link: .reconnecting, isKnown: true, mode: .silent) == .page)
        #expect(CoolerFacts.screen(link: .idle, isKnown: true, mode: .automatic) == .page)
        #expect(CoolerFacts.screen(link: .guardFailed, isKnown: true, mode: .maximum) == .guardFailed)
    }

    @Test func anUnknownNumberIsADashNeverZero() {
        #expect(CoolerFacts.degrees(nil) == "–")
        #expect(CoolerFacts.degrees(62.4) == "62°")
        #expect(CoolerFacts.degrees(-3) == "-3°")
        #expect(CoolerFacts.watts(nil) == "–")
        #expect(CoolerFacts.watts(14) == "14 W")
        #expect(CoolerFacts.hottest(ChipTemperature(cpuC: 62, gpuC: 71)) == 71)
        #expect(CoolerFacts.hottest(ChipTemperature(cpuC: 62)) == 62)
        #expect(CoolerFacts.hottest(ChipTemperature()) == nil)
        #expect(CoolerFacts.hottest(nil) == nil)
    }

    @Test func theScaleRunsFrom20To100AndTheFloatIsTheTopStep() {
        #expect(CoolerFacts.scale(60) == 0.5)
        #expect(CoolerFacts.scale(5) == 0 && CoolerFacts.scale(105) == 1)
        #expect(CoolerFacts.limit(CoolerRules()) == 75)
    }

    @Test func theWeightiestHoldIsSaidInOneLine() {
        func line(_ holds: [CoolerHold]) -> String? {
            CoolerFacts.note(holds: holds, air: CoolerAir(source: .airConditioned, dewPointC: 18, lowestPlateC: 20), usesWeather: false, hasLocation: true)?.text
        }
        #expect(line([]) == nil)
        #expect(line([.dew, .night]) == "Ditahan biar nggak berembun")
        #expect(line([.weakAdapter]) == "Adaptornya lemah, pakai 45 W ke atas")
        for hold: CoolerHold in [.chipUnreadable, .onBattery, .night, .drying, .noEffect, .tooHot] { #expect(line([hold])?.isEmpty == false) }
        let lines = [CoolerHold.dew, .weakAdapter, .chipUnreadable, .onBattery, .night, .drying, .noEffect, .tooHot].compactMap { line([$0]) }
        #expect(Set(lines).count == 8)
    }

    /// Lost and still running: the warning comes before "not connected".
    @Test func aCoolerOutOfReachIsTheFirstThingToSay() {
        let note = CoolerFacts.note(holds: [.outOfReach, .dew], air: .careful, usesWeather: true, hasLocation: false, isLost: true)
        #expect(note?.text == "Nggak kejangkau, cabut dayanya" && note?.asksUnplugged == true)
        #expect(CoolerFacts.note(holds: [], air: .careful, usesWeather: false, hasLocation: true, isLost: true)?.asksUnplugged == false)
    }

    /// It starts by itself when it gets power, so a cooler that is off and away gets a word about that.
    @Test func switchedOffAndNotConnectedSaysWhenToPlugItIn() {
        func text(_ link: CoolerLink, _ holds: [CoolerHold] = []) -> String? {
            CoolerFacts.note(holds: holds, air: .careful, usesWeather: true, hasLocation: false, waitsOff: link)?.text
        }
        #expect(text(.reconnecting) == "Buka Awet dulu, baru colok dayanya")
        #expect(text(.bluetoothOff) == "Jangan dicolok dulu, Awet nggak bisa jaga")
        #expect(text(.guardFailed) == text(.bluetoothOff) && text(.noPermission) == text(.bluetoothOff))
        #expect(text(.reconnecting, [.outOfReach]) == "Nggak kejangkau, cabut dayanya")
    }

    @Test func followingTheWeatherWithoutLocationSaysWhichLimitIsUsed() {
        let note = CoolerFacts.note(holds: [.dew], air: .careful, usesWeather: true, hasLocation: false)
        #expect(note?.text == "Tanpa izin lokasi: batas 29°" && note?.asksLocation == true)
        #expect(CoolerFacts.note(holds: [], air: .careful, usesWeather: true, hasLocation: false)?.asksLocation == true)
        #expect(CoolerFacts.note(holds: [.tooHot], air: .careful, usesWeather: true, hasLocation: false)?.asksLocation == false)
        #expect(CoolerFacts.note(holds: [], air: .careful, usesWeather: false, hasLocation: false) == nil)
        #expect(CoolerFacts.note(holds: [], air: .careful, usesWeather: true, hasLocation: true) == nil)
    }

    /// Held at the dew point of the street, a room with AC cools half of the time for nothing. One press mends that.
    @Test func heldBackWhereNobodyChoseTheAirItAsksForAC() {
        let cooler = DemoCooler()
        cooler.holds = [.dew]
        cooler.setAir(.weather, wifi: nil)
        cooler.currentPlace = CoolerPlace(wifi: "Kafe", air: .weather)
        cooler.air = CoolerAir(source: .weather, dewPointC: 24, lowestPlateC: 26)
        #expect(cooler.mayBeInAC)
        let note = CoolerFacts.note(holds: cooler.holds, air: cooler.air, usesWeather: true, hasLocation: true, mayBeInAC: cooler.mayBeInAC)
        #expect(note?.text == "Ditahan biar nggak berembun" && note?.asksAC == true)
        // Chosen by hand, without the permission, with another reason or in a room with AC there is nothing to ask.
        cooler.currentPlace?.isChosen = true
        #expect(!cooler.mayBeInAC)
        cooler.currentPlace?.isChosen = false
        cooler.hasLocationPermission = false
        #expect(!cooler.mayBeInAC)
        cooler.hasLocationPermission = true
        cooler.holds = [.tooHot, .dew]
        #expect(!cooler.mayBeInAC)
        cooler.holds = [.dew]
        cooler.air = .airConditionedRoom
        #expect(!cooler.mayBeInAC)
    }

    @Test func theWeatherIsUsedUnlessTheAirIsTakenAsAC() {
        let rumah = CoolerPlace(wifi: "Rumah", air: .airConditioned)
        #expect(!CoolerFacts.usesWeather(place: rumah, air: .careful))
        #expect(CoolerFacts.usesWeather(place: CoolerPlace(wifi: "Kafe", air: .weather), air: .careful))
        #expect(CoolerFacts.usesWeather(place: nil, air: .careful))
        #expect(!CoolerFacts.usesWeather(place: nil, air: CoolerAir(source: .airConditioned, dewPointC: 18, lowestPlateC: 20)))
    }

    @Test func theObjectsSayOneSentenceEach() {
        let reading = CoolerReading(date: Date(), plateC: 20, hotC: 41, rpm: 3900, watts: 14)
        let air = CoolerAir(source: .airConditioned, dewPointC: 18, lowestPlateC: 20)
        #expect(CoolerFacts.spokenPlate(reading, air: air) == "Pelat 20°, paling dingin 20°, titik embun 18°")
        #expect(CoolerFacts.spokenPlate(nil, air: .careful) == "Pelat belum kebaca, paling dingin 29°, titik embun belum diketahui")
        #expect(CoolerFacts.spokenCooling(reading, output: .level(2)) == "Dingin 14 W, tingkat 2")
        #expect(CoolerFacts.spokenCooling(reading, output: .fanOnly) == "Dingin 14 W, kipas aja")
        #expect(CoolerFacts.spokenCooling(nil, output: .off) == "Dingin belum kebaca")
        #expect(CoolerFacts.spokenFan(reading) == "Kipas 3.900 rpm")
        #expect(CoolerFacts.spokenFan(nil) == "Kipas belum kebaca")
    }

    @Test func layersFollowTheLevel() {
        #expect(CoolerFacts.layers(.level(3)) == 3 && CoolerFacts.layers(.fanOnly) == 0 && CoolerFacts.layers(.off) == 0)
        #expect(CoolerFacts.plateFill(20) == 0.5 && CoolerFacts.plateFill(-3) == 0 && CoolerFacts.plateFill(60) == 1)
    }

    @Test func theFanAndArrowsMoveOnlyWhileTheFanTurnsAndMotionIsAllowed() {
        let spinning = CoolerReading(date: Date(), plateC: 20, hotC: 41, rpm: 3900, watts: 14)
        let stopped = CoolerReading(date: Date(), plateC: 20, hotC: 41, rpm: 0, watts: 0)
        #expect(CoolerFacts.turns(link: .connected, reading: spinning, isStill: false))
        #expect(!CoolerFacts.turns(link: .connected, reading: spinning, isStill: true))
        #expect(!CoolerFacts.turns(link: .connected, reading: stopped, isStill: false))
        #expect(!CoolerFacts.turns(link: .reconnecting, reading: spinning, isStill: false))
        #expect(!CoolerFacts.turns(link: .connected, reading: nil, isStill: false))
    }

    @Test func theChartNeedsThreeSamples() {
        let sample = CoolerSample(date: Date(), chipC: 60, plateC: 20)
        #expect(!CoolerFacts.hasChart([sample, sample]))
        #expect(CoolerFacts.hasChart([sample, sample, sample]))
    }
}
