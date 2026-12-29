import AwetCore
import Foundation
import Testing
@testable import AwetScreens

/// The rules and places pages: what the handles, cards and drafts do.
@MainActor
struct CoolerRulesTests {
    private let steps: [Double] = [50, 57, 64, 70, 75]

    @Test func aStepStopsTwoDegreesBeforeItsNeighboursAndAtTheEnds() {
        #expect(CoolerFacts.moveStep(steps, 1, to: 60) == [50, 60, 64, 70, 75])
        #expect(CoolerFacts.moveStep(steps, 1, to: 90) == [50, 62, 64, 70, 75])
        #expect(CoolerFacts.moveStep(steps, 1, to: 10) == [50, 52, 64, 70, 75])
        #expect(CoolerFacts.moveStep(steps, 0, to: 10)[0] == 40)
        #expect(CoolerFacts.moveStep(steps, 4, to: 120)[4] == 95)
    }

    @Test func aDragMovesFromWhereItWasGrabbed() {
        #expect(CoolerFacts.dragStep(steps, 1, from: 57, translation: 0, perDegree: 11.4) == steps)
        #expect(CoolerFacts.dragStep(steps, 1, from: 57, translation: 22.8, perDegree: 11.4)[1] == 59)
        #expect(CoolerFacts.dragStep(steps, 1, from: 57, translation: -34.2, perDegree: 11.4)[1] == 54)
    }

    @Test func anOffSwitchSaysWhatHappensInstead() {
        var rules = CoolerRules()
        #expect(CoolerFacts.batteryLine(rules) == "Mulai 35°")
        #expect(CoolerFacts.nightLine(rules) == "22.00 sampai 06.00")
        #expect(CoolerFacts.chargerLine(rules) == "Tetap jalan")
        #expect(CoolerFacts.lightLine(rules) == "Nyala")
        rules.followsBattery = false
        rules.quietAtNight = false
        rules.runsOnBattery = false
        rules.light = false
        #expect(CoolerFacts.batteryLine(rules) == "Cuma lihat suhu chip")
        #expect(CoolerFacts.nightLine(rules) == "Malam sama kayak siang")
        #expect(CoolerFacts.chargerLine(rules) == "Dingin mati")
        #expect(CoolerFacts.lightLine(rules) == "Mati")
    }

    @Test func aLostCoolerIsSaidBeforeAnyHoldAndCanBeSearched() {
        let note = CoolerFacts.note(holds: [.dew], air: .careful, usesWeather: true, hasLocation: false, isLost: true)
        #expect(note?.text == "Pendinginnya belum nyambung" && note?.asksSearch == true && note?.asksLocation == false)
    }

    @Test func aPlaceShowsTheLimitThePlateReallyGetsThere() {
        #expect(CoolerFacts.lowestPlate(.airConditioned, outside: nil) == 20)
        #expect(CoolerFacts.lowestPlate(.weather, outside: nil) == 29)
        #expect(CoolerFacts.lowestPlate(.weather, outside: 27) == 29)
        #expect(CoolerFacts.lowestPlate(.weather, outside: -5) == 10)
        #expect(CoolerFacts.lowestPlate(.weather, outside: 35) == 35)
    }

    @Test func theWeatherServiceIsNamedWheneverWeatherIsUsed() {
        let ac = CoolerPlace(wifi: "Rumah", air: .airConditioned)
        let cafe = CoolerPlace(wifi: "Kafe", air: .weather)
        #expect(!CoolerFacts.showsWeatherSource(current: ac, places: [ac], air: .careful, outside: nil))
        #expect(CoolerFacts.showsWeatherSource(current: ac, places: [ac], air: .careful, outside: 27))
        #expect(CoolerFacts.showsWeatherSource(current: ac, places: [ac, cafe], air: .careful, outside: nil))
        #expect(CoolerFacts.showsWeatherSource(current: nil, places: [], air: .careful, outside: nil))
    }

    @Test func thePlacePageSaysTheOneThingThatIsMissing() {
        let rumah = CoolerPlace(wifi: "Rumah", air: .airConditioned)
        #expect(CoolerFacts.placeWarning(hasLocation: true, link: .connected, current: rumah) == nil)
        let noPermission = CoolerFacts.placeWarning(hasLocation: false, link: .guardFailed, current: nil)
        #expect(noPermission?.text == "Berlaku sampai ganti jaringan" && noPermission?.asksLocation == true)
        #expect(CoolerFacts.placeWarning(hasLocation: true, link: .guardFailed, current: nil)?.text == "Pendinginnya nggak bisa diatur")
        let unnamed = CoolerFacts.placeWarning(hasLocation: true, link: .connected, current: nil)
        #expect(unnamed?.text == "Berlaku sampai ganti jaringan" && unnamed?.asksLocation == false)
    }

    @Test func withoutAWiFiNameTheChoiceIsReadFromTheAir() {
        #expect(CoolerFacts.chosenAir(place: nil, air: CoolerAir(source: .airConditioned, dewPointC: 18, lowestPlateC: 20)) == .airConditioned)
        #expect(CoolerFacts.chosenAir(place: nil, air: .careful) == nil)
        #expect(CoolerFacts.chosenAir(place: CoolerPlace(wifi: "Kafe", air: .weather), air: .careful) == nil)
        #expect(CoolerFacts.chosenAir(place: CoolerPlace(wifi: "Kafe", air: .weather, isChosen: true), air: .careful) == .weather)
    }

    @Test func theDemoCoolerKeepsAChoiceWithoutAWiFiName() {
        let cooler = DemoCooler()
        cooler.currentPlace = nil
        cooler.air = .careful
        cooler.setAir(.airConditioned, wifi: nil)
        #expect(cooler.air.source == .airConditioned && cooler.air.lowestPlateC == 20)
        cooler.setAir(nil, wifi: nil)
        #expect(cooler.air.source == .weather && cooler.air.lowestPlateC == 29)
    }

    @Test func changedRulesStayADraftUntilTheyAreUsed() {
        let cooler = CountingCooler()
        let model = CoolerPageModel()
        #expect(!model.isChanged(cooler))
        model.edit(cooler) { $0.light = false }
        #expect(model.isChanged(cooler) && !model.rules(cooler).light)
        #expect(cooler.ruled.isEmpty)
        model.apply(cooler)
        #expect(cooler.ruled.map(\.light) == [false] && !model.isChanged(cooler))
    }

    @Test func backToTheStartIsADraftToo() {
        let cooler = CountingCooler()
        var changed = CoolerRules()
        changed.steps = [45, 57, 64, 70, 75]
        cooler.setRules(changed)
        cooler.ruled = []
        let model = CoolerPageModel()
        model.restoreDefaults()
        #expect(model.rules(cooler) == CoolerRules() && model.isChanged(cooler) && cooler.ruled.isEmpty)
    }

    @Test func leavingWithAChangedDraftAsksOnce() {
        let cooler = CountingCooler()
        let model = CoolerPageModel()
        model.open(.rules)
        model.back(cooler)
        #expect(model.place == .home && !model.asksDiscard)
        model.open(.rules)
        model.edit(cooler) { $0.light = false }
        model.back(cooler)
        #expect(model.place == .rules && model.asksDiscard)
        model.discard()
        #expect(model.place == .home && !model.asksDiscard && !model.isChanged(cooler))
    }

    @Test func goingElsewhereKeepsAChangedDraftAndForgetsAnUnchangedPage() {
        let cooler = CountingCooler()
        let model = CoolerPageModel()
        model.open(.places)
        model.leave(cooler)
        #expect(model.place == .home)
        model.open(.rules)
        model.edit(cooler) { $0.light = false }
        model.leave(cooler)
        #expect(model.place == .rules && model.isChanged(cooler))
    }

    @Test func searchFindsTheRulesAndThePlaces() {
        let targets = SearchCatalog.targets(apps: [], groups: [])
        #expect(targets.first { $0.title == "Aturan pendingin" }?.request == CoolerPage.rulesRequest)
        #expect(targets.first { $0.title == "Tempat pendingin" }?.request == CoolerPage.placesRequest)
    }
}
