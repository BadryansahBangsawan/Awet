import AppKit
import AwetCore
import Foundation
import Testing

@testable import AwetScreens

private let strong = NSEvent.ModifierFlags([.control, .option]).rawValue

@MainActor
struct SetupEditTests {
    private let folder = "/tmp/proyek"

    @Test func itemsAreGroupedOneTilePerAppAndTerminalFolder() {
        let groups = SetupEdit.groups(DemoSetups.four[0].items)
        #expect(Set(groups.map(\.id)).count == groups.count)
        #expect(groups.flatMap(\.items).count == DemoSetups.four[0].items.count)
    }

    @Test func movingATileKeepsEveryItem() {
        let items = (1...4).map { SetupItem(.folder(path: "/p\($0)")) }
        let moved = SetupEdit.move(group: items[3].id, to: 0, in: items)
        #expect(moved.map(\.id) == [items[3], items[0], items[1], items[2]].map(\.id))
        #expect(SetupEdit.move(group: items[0].id, to: 99, in: items).count == 4)
    }

    @Test func emptyCommandsAreDropped() {
        let made = SetupEdit.commands(["bun dev", "  ", "git pull"], folder: folder, terminal: nil, replacing: [], in: [])
        #expect(made.count == 2)
    }

    @Test func aShortcutNeedsAStrongModifierAndMustBeFree() {
        var first = DemoSetups.four[0]
        first.shortcut = SetupShortcut(keyCode: 18, modifiers: strong, label: "1")
        let other = UUID()
        #expect(SetupEdit.conflict(first.shortcut!, for: first.id, setups: [first], system: []) == nil)
        #expect(SetupEdit.conflict(first.shortcut!, for: other, setups: [first], system: []) != nil)
        let weak = SetupShortcut(keyCode: 8, modifiers: NSEvent.ModifierFlags.command.rawValue, label: "C")
        #expect(SetupEdit.conflict(weak, for: other, setups: [], system: []) != nil)
    }
}

@MainActor
struct SetupFlowTests {
    private func demo(_ state: DemoSetups.State = .ready) -> DemoSetups {
        let demo = DemoSetups(state)
        demo.stepDelay = 0
        return demo
    }

    @Test func aSwitchThatClosesSomethingAsksFirstAndCancelOpensNothing() async {
        let setups = demo(.beforeSwitch)
        let flow = SetupFlow(setups: setups)
        await flow.start(setups.setups[1].id)
        #expect(flow.plan != nil)
        #expect(flow.answers.closeRunningWork.isEmpty)
        #expect(!flow.answers.runsCode)
        flow.cancel()
        #expect(flow.plan == nil)
        #expect(setups.activeID != setups.setups[1].id)
    }

    @Test func aYesToClosingTheRestAsksAboutThatAndOpensNothingAgain() async {
        let setups = demo(.active)
        let chat = AppReference(bundleID: "test.chat", name: "Chat"), setup = setups.setups[0]
        let offer = SetupOffer(setupID: setup.id, name: setup.name, reason: .closeOthers([chat]), expires: .distantFuture)
        setups.offers = [offer]
        let flow = SetupFlow(setups: setups)
        await flow.accept(offer.id)
        #expect(flow.plan?.opens.isEmpty == true && flow.plan?.closes == [chat])
    }

    @Test func confirmingOpensTheSetup() async {
        let setups = demo(.beforeSwitch)
        let flow = SetupFlow(setups: setups)
        await flow.start(setups.setups[1].id)
        await flow.confirm()
        #expect(setups.activeID == setups.setups[1].id)
    }

    @Test func aNewSetupOpensItsEditorAndCanBeDeletedAndBroughtBack() async {
        let setups = demo(.empty)
        let flow = SetupFlow(setups: setups)
        flow.create(flow.newSetup)
        let id = setups.setups[0].id
        #expect(flow.route == .editor(id))
        await flow.delete(id)
        #expect(setups.setups.isEmpty)
        setups.undoDelete()
        #expect(setups.setups.map(\.id) == [id])
    }
}

@MainActor
struct SetupHotKeyTests {
    private final class Registrar: HotKeyRegistrar {
        var onPress: (UInt32) -> Void = { _ in }
        var registered: [UInt32] = []
        var refuses = false
        func register(_ shortcut: SetupShortcut, id: UInt32) -> Bool {
            if !refuses { registered.append(id) }
            return !refuses
        }
        func unregisterAll() { registered = [] }
    }

    private var setup: WorkSetup {
        var setup = DemoSetups.four[1]
        setup.shortcut = SetupShortcut(keyCode: 19, modifiers: strong, label: "2")
        return setup
    }

    @Test func aPressNamesItsSetup() {
        let registrar = Registrar()
        let keys = SetupHotKeys(registrar: registrar)
        var pressed: [UUID] = []
        keys.onPress = { pressed.append($0) }
        let setup = setup
        keys.sync([DemoSetups.four[0], setup])
        #expect(registrar.registered.count == 1)
        registrar.onPress(registrar.registered[0])
        #expect(pressed == [setup.id])
        keys.pause()
        #expect(registrar.registered.isEmpty)
        keys.resume()
        #expect(registrar.registered.count == 1)
    }

    @Test func aRefusedShortcutIsKnown() {
        let registrar = Registrar()
        registrar.refuses = true
        let keys = SetupHotKeys(registrar: registrar)
        let setup = setup
        keys.sync([setup])
        #expect(keys.refused == [setup.id])
    }
}

@MainActor
struct SetupSearchTests {
    @Test func aSetupIsFoundByNameAndAsksTheRoomToOpenIt() throws {
        let setup = DemoSetups.four[2]
        let found = SearchCatalog.targets(apps: [], groups: [], setups: [setup]).filter { $0.title == setup.name }
        let target = try #require(found.first)
        #expect(target.room == .setup)
        #expect(target.request == "open." + setup.id.uuidString)
    }
}
