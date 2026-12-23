import Foundation
import Testing
import AwetCore
@testable import AwetEngine

@MainActor
@Suite struct UpdateSafetyTests {
    private let feed = "https://example.test/appcast.xml"

    /// An installed 1.0 with a feed, and a download that may differ from what the feed promises.
    private func run(
        downloadID: String = "com.example.sparkle", downloadVersion: String = "2.0", appcast: String? = nil,
        downloadInfo: [String: Any] = [:], prepare: (Fixture, AppInfo) throws -> Void = { _, _ in }
    ) async throws -> (fixture: Fixture, app: AppInfo, service: LiveAppsService) {
        let fixture = try Fixture()
        let app = try fixture.makeApp(
            at: "Applications/Sparkle.app", bundleID: "com.example.sparkle", name: "Sparkle",
            extraInfo: ["SUFeedURL": feed, "CFBundleVersion": "100"])
        let new = try fixture.makeApp(
            at: "Downloads/New.app", bundleID: downloadID, name: "Sparkle", version: downloadVersion, extraInfo: downloadInfo)
        fixture.configureCodesign(teamByPath: ["/": "SAME123"])
        let link = "https://example.test/new.app"
        fixture.http.setData(Data((appcast ?? Fixture.appcastXML(version: "2.0", url: link)).utf8), for: feed)
        fixture.http.setDownload(new.url, for: link)
        try prepare(fixture, app)
        let service = LiveAppsService(environment: fixture.env)
        await service.loadApps()
        await service.checkUpdates()
        await service.update([app.id])
        return (fixture, app, service)
    }

    private func version(_ app: AppInfo) -> String? { BundleMetadataReader.read(at: app.url)?.version }

    private func failed(_ service: LiveAppsService) -> Bool {
        if case .failed = service.updates.value?.first?.state { true } else { false }
    }

    @Test func openAppIsNotReplaced() async throws {
        let ran = try await run { fixture, _ in fixture.env.isRunning = { _, _ in true } }
        let (fixture, app, service) = ran
        defer { withExtendedLifetime((fixture, app)) {} }
        #expect(version(app) == "1.0")
        #expect(failed(service))
    }

    @Test func anotherAppOfTheSameMakerIsNotInstalled() async throws {
        let ran = try await run(downloadID: "com.example.installer")
        let (fixture, app, service) = ran
        defer { withExtendedLifetime((fixture, app)) {} }
        #expect(version(app) == "1.0")
        #expect(failed(service))
    }

    @Test func olderDownloadIsNotInstalled() async throws {
        let ran = try await run(downloadVersion: "0.9")
        let (fixture, app, service) = ran
        defer { withExtendedLifetime((fixture, app)) {} }
        #expect(version(app) == "1.0")
        #expect(failed(service))
    }

    @Test func downloadForANewerMacOSIsNotInstalled() async throws {
        let ran = try await run(downloadInfo: ["LSMinimumSystemVersion": "99.0"])
        let (fixture, app, service) = ran
        defer { withExtendedLifetime((fixture, app)) {} }
        #expect(version(app) == "1.0")
        #expect(failed(service))
    }

    @Test func oldVersionThatCannotBeDeletedNeverComesBackBroken() async throws {
        let ran = try await run { fixture, _ in
            let locked = try fixture.writeFile("Applications/Sparkle.app/Contents/Locked/file").deletingLastPathComponent()
            try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: locked.path)
        }
        let (fixture, app, service) = ran
        defer { withExtendedLifetime((fixture, app)) {} }
        #expect(version(app) == "2.0")
        #expect(service.updates.value?.first?.state == .done)
        let left = try FileManager.default.contentsOfDirectory(atPath: fixture.url("Applications").path)
        #expect(left == ["Sparkle.app"], "\(left)")
    }

    /// The new version fails its last check and the folder no longer takes the old one back.
    @Test(arguments: [true, false]) func oldVersionThatCannotGoBackIsKept(trashWorks: Bool) async throws {
        let ran = try await run { fixture, app in
            let normal = fixture.runner.handler
            let folder = app.url.deletingLastPathComponent().path
            fixture.runner.handler = { tool, words in
                guard words.contains("--verify"), words.last == app.url.path else { return normal(tool, words) }
                try? FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder)
                return ProcessResult(status: 1, stdout: "", stderr: "invalid signature")
            }
            if !trashWorks { fixture.env.trash = { _ in throw CocoaError(.fileWriteUnknown) } }
        }
        let (fixture, app, service) = ran
        defer { withExtendedLifetime((fixture, app)) {} }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: fixture.url("Applications").path)
        guard case .failed(let text) = service.updates.value?.first?.state else { Issue.record("not failed"); return }
        let path = try #require(text.range(of: "/").map { String(text[$0.lowerBound...]) })
        #expect(BundleMetadataReader.read(at: URL(fileURLWithPath: path))?.version == "1.0", "\(text)")
        if !trashWorks { try? FileManager.default.removeItem(at: URL(fileURLWithPath: path).deletingLastPathComponent()) }
    }

    @Test func teamIsProvenByAppleNotByALabel() async throws {
        let (fixture, _, _) = try await run()
        let checks = fixture.runner.calls.filter { $0.arguments.contains("--verify") }
        #expect(!checks.isEmpty)
        #expect(checks.allSatisfy { call in
            call.arguments.contains(#"-R=anchor apple generic and certificate leaf[subject.OU] = "SAME123""#)
        }, "anyone can write a team id into an ad-hoc signature")
    }

    @Test func onlyVersionsMeantForThisMacAreOffered() async throws {
        let items = """
        <item><sparkle:version>300</sparkle:version><sparkle:shortVersionString>3.0</sparkle:shortVersionString>
          <sparkle:channel>beta</sparkle:channel><enclosure url="https://example.test/beta.app"/></item>
        <item><sparkle:version>400</sparkle:version><sparkle:shortVersionString>4.0</sparkle:shortVersionString>
          <sparkle:minimumSystemVersion>99.0</sparkle:minimumSystemVersion><enclosure url="https://example.test/future.app"/></item>
        <item><sparkle:version>200</sparkle:version><sparkle:shortVersionString>2.0</sparkle:shortVersionString>
          <enclosure url="https://example.test/new.app"/>
          <sparkle:deltas><enclosure url="https://example.test/200-100.delta" sparkle:deltaFrom="100"/></sparkle:deltas></item>
        """
        let ran = try await run(
            appcast: #"<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel>\#(items)</channel></rss>"#)
        let (fixture, app, service) = ran
        defer { withExtendedLifetime((fixture, app)) {} }
        #expect(service.updates.value?.first?.newVersion == "2.0")
        #expect(version(app) == "2.0")
    }

    @Test func buildNumberIsComparedWithTheBuildNumber() async throws {
        let item = #"<item><enclosure url="https://example.test/new.app" sparkle:version="100"/></item>"#
        let ran = try await run(
            appcast: #"<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle"><channel>\#(item)</channel></rss>"#)
        let (fixture, app, service) = ran
        defer { withExtendedLifetime((fixture, app)) {} }
        #expect(service.updates.value?.isEmpty == true)
    }

    /// A second check keeps the list on the screen while it looks, and what was done to a row.
    @Test func checkingAgainKeepsTheListMeanwhile() async throws {
        let ran = try await run(downloadVersion: "0.9")
        let (fixture, app, service) = ran
        defer { withExtendedLifetime((fixture, app)) {} }
        let check = Task { await service.checkUpdates() }
        while fixture.http.requests.filter({ $0 == feed }).count < 2 {
            #expect(service.updates.value?.count == 1)
            await Task.yield()
        }
        #expect(service.updates.value?.count == 1)
        await check.value
        #expect(failed(service))
    }

    @Test func anUninstalledAppLeavesTheListOfUpdates() async throws {
        let fixture = try Fixture()
        let app = try fixture.makeApp(
            at: "Applications/Sparkle.app", bundleID: "com.example.sparkle", name: "Sparkle",
            extraInfo: ["SUFeedURL": feed, "CFBundleVersion": "100"])
        fixture.http.setData(Data(Fixture.appcastXML(version: "2.0", url: "https://example.test/new.app").utf8), for: feed)
        let service = LiveAppsService(environment: fixture.env)
        await service.checkUpdates()
        #expect(service.updates.value?.count == 1)
        let plan = await service.plan(for: app)
        _ = await service.uninstall(plan, only: Set(plan.leftovers.map(\.id)))
        #expect(service.updates.value?.isEmpty == true)
    }
}
