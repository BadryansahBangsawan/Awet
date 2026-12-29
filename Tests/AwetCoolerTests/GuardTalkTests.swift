import AwetCore
import Foundation
import Testing
@testable import AwetCooler

struct GuardTalkTests {
    @Test func ordersAndReportsSurviveThePipe() throws {
        let order = GuardOrder(number: 7, output: .level(3), lowestPlateC: 20, light: true, cooler: UUID(), searches: true)
        #expect(try JSONDecoder().decode(GuardOrder.self, from: JSONEncoder().encode(order)) == order)
        let reading = CoolerReading(date: Date(timeIntervalSince1970: 1_798_000_000), plateC: -2, hotC: 41, rpm: 3400, watts: 14)
        let report = GuardReport(number: 7, link: .connected, reading: reading, output: .fanOnly, holds: [.dew])
        let line = try JSONEncoder().encode(report)
        #expect(!line.contains(UInt8(ascii: "\n")))
        #expect(try JSONDecoder().decode(GuardReport.self, from: line) == report)
    }
}
