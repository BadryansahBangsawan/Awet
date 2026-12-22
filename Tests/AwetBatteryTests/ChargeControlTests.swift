import Testing
@testable import AwetBattery

@Suite struct ChargeControlTests {
    private func key(_ type: String, _ size: Int, _ attributes: UInt8 = 0xD4, _ bytes: [UInt8] = [0]) -> (info: SMCKeyInfo, bytes: [UInt8]) {
        (SMCKeyInfo(type: type, size: size, attributes: attributes), bytes)
    }

    @Test func findsTheModernKeys() {
        #expect(ChargeSupport.probe(SimulatedMac(level: 50))
            == .supported(ChargeHardware(stop: .chte, adapter: .chie, hasLED: true)))
    }

    @Test func findsTheOldKeys() {
        let mac = SimulatedMac(level: 50, keys: ["CH0B": key("ui8 ", 1), "CH0C": key("ui8 ", 1), "CH0I": key("ui8 ", 1)])
        #expect(ChargeSupport.probe(mac) == .supported(ChargeHardware(stop: .ch0bc, adapter: .ch0i, hasLED: false)))
        let controller = ChargeController(smc: mac, hardware: ChargeHardware(stop: .ch0bc, adapter: .ch0i, hasLED: false))
        #expect(controller.run(.stopCharging))
        #expect(mac.writes == [.stopCH0B, .stopCH0C])
        #expect(controller.observe() == ControlState(chargingAllowed: false, adapterConnected: true))
    }

    @Test(arguments: [("ui32", 0, UInt8(0xD4)), ("hex_", 4, 0xD4), ("ui32", 4, 0x84)])
    func rejectsAPlaceholderOrReadOnlyStopKey(type: String, size: Int, attributes: UInt8) {
        let mac = SimulatedMac(level: 50, keys: ["CHTE": key(type, size, attributes)])
        #expect(ChargeSupport.probe(mac) == .unsupported(.noControl))
    }

    @Test func reportsTheFirmwareRangeAsUnsupported() {
        let mac = SimulatedMac(level: 50, keys: ["bfF0": key("ui8 ", 1), "bfD0": key("ui32", 4), "bfE0": key("ui32", 4)])
        #expect(ChargeSupport.probe(mac) == .unsupported(.firmwareRange))
        #expect(ChargeSupport.probe(nil) == .unsupported(.noSMC))
    }

    @Test(arguments: ["CHTE", "CHIE"])
    func aKeyThatDoesNotAnswerIsNotTakenForAbsent(key: String) {
        let mac = SimulatedMac(level: 50)
        mac.silent = [key]
        #expect(ChargeSupport.probe(mac) == .unsupported(.noSMC))
    }

    @Test func thisMacTellsAnAbsentKeyFromAPresentOne() {
        guard let smc = AppleSMC() else { return }
        #expect(smc.lacks("ZZZZ") && smc.info("ZZZZ") == nil)
        #expect(!smc.lacks("B0RM"))
        #expect(ChargeSupport.probe(smc) != .unsupported(.noSMC))
    }

    @Test func onlySevenKeysCanEverBeWritten() {
        #expect(Set(ChargeWrite.allCases.map(\.key)) == ["CHTE", "CH0B", "CH0C", "CHIE", "CH0I", "CH0J", "ACLC"])
        #expect(ChargeWrite.stopCHTE.bytes == [1, 0, 0, 0])
        #expect(ChargeWrite.cutCHIE.bytes == [8])
    }

    @Test func restoreChecksThatItTook() {
        let mac = SimulatedMac(level: 50)
        let controller = ChargeController(smc: mac, hardware: ChargeHardware(stop: .chte, adapter: .chie, hasLED: true))
        controller.run(.stopCharging)
        controller.run(.cutAdapter)
        #expect(!mac.isNormal)
        mac.refusesWrites = true
        #expect(!controller.restore())
        mac.refusesWrites = false
        #expect(controller.restore())
        #expect(mac.isNormal)
    }
}
