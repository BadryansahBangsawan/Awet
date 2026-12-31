import AwetCore
import Foundation
import Testing
@testable import AwetApp

@MainActor
struct ProblemReportTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("awet-report-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func crash(_ app: String, at time: String, symbol: String) -> String {
        """
        {"app_name":"\(app)","timestamp":"\(time)","app_version":"1.0.0"}
        {"procPath":"/Users/budi/Awet.app","exception":{"type":"EXC_BREAKPOINT","signal":"SIGTRAP"},"faultingThread":0,
        "termination":{"indicator":"Trace/BPT trap: 5"},"threads":[{"frames":[{"imageOffset":64,"symbol":"\(symbol)","imageIndex":0}]}],
        "usedImages":[{"name":"Awet","path":"/Users/budi/Awet.app/Contents/MacOS/Awet"}]}
        """
    }

    @Test func everyPartOfAwetIsInIt() async throws {
        let text = await ProblemReport(services: Demo.services(), crashFolder: try folder()).text()
        for part in ["awet: 1.0.0", "macOS: ", "permissions: disk granted", "junk: ", "apps: ", "setups: ", "agents: ", "ssd care: ", "crashes: none", "Awet demo"] {
            #expect(text.contains(part), "\(part)")
        }
    }

    @Test func noNameOfASetupAppDiskOrFolderIsInIt() async throws {
        let services = Demo.services()
        let text = await ProblemReport(services: services, crashFolder: try folder()).text()
        let names = services.setups.setups.map(\.name) + services.storage.disks.map(\.name)
            + services.cleanup.groups.flatMap(\.items).map(\.name) + services.agents.sessions.map(\.project)
        #expect(names.count > 10)
        for name in names where name.count > 4 && name != "macOS" { #expect(!text.contains(name), "\(name)") }
    }

    @Test func theCoolerIsInItWithoutWifiNamesOrIdentifiers() async throws {
        let cooler = DemoCooler()
        cooler.holds = [.dew]
        let services = Demo.services(cooler: cooler)
        let text = await ProblemReport(services: services, crashFolder: try folder()).text()
        #expect(text.contains("cooler: known, link connected, mode automatic, guard failed false"))
        #expect(text.contains("cooler reading: plate 20, hot 41, 3900 rpm, 14 W, output level 2, holds dew"))
        #expect(text.contains("cooler air: air conditioned, lowest plate 20"))
        #expect(!cooler.places.isEmpty)
        for place in cooler.places { #expect(!text.contains(place.wifi), "\(place.wifi)") }
        #expect(text.contains("cooler may run: false"))
        cooler.link = .guardFailed
        cooler.holds = [.outOfReach]
        cooler.reading = nil
        let failed = await ProblemReport(services: services, crashFolder: try folder()).text()
        #expect(failed.contains("cooler may run: true"))
        #expect(failed.contains("guard failed true") && failed.contains("cooler reading: none"))
    }

    @Test func theLastCrashesSayWhyAndWhereWithoutPaths() throws {
        let folder = try folder()
        for day in 10...14 {
            try crash("Awet", at: "2026-12-\(day)", symbol: "day\(day)").write(
                to: folder.appendingPathComponent("Awet-2026-12-\(day)-101010.ips"), atomically: true, encoding: .utf8)
        }
        try crash("Lain", at: "2026-12-20", symbol: "other").write(
            to: folder.appendingPathComponent("Lain-2026-12-20-101010.ips"), atomically: true, encoding: .utf8)
        try "not a report".write(to: folder.appendingPathComponent("Awet-2026-12-15-101010.ips"), atomically: true, encoding: .utf8)
        let found = CrashFile.latest(in: folder)
        #expect(found.count == 2)
        #expect(found.first == "crash: Awet 1.0.0 at 2026-12-14, EXC_BREAKPOINT, SIGTRAP, Trace/BPT trap: 5\n  Awet day14")
        #expect(!found.joined().contains("budi"))
    }

    @Test func whatNamesTheUserIsCovered() {
        let words = PrivateWords(home: "/Users/budi", names: ["budi", "Budi Santoso", "", "Mac Budi"])
        let text = words.cover("/Users/budi/a, /Users/lain/b, BUDI SANTOSO, budi@contoh.id, /Volumes/Disk Budi/c")
        #expect(text == "~/a, …/b, …, …, …/c")
    }
}
