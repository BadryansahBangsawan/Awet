import Foundation
import Testing
import AwetCore
@testable import AwetEngine

@MainActor
@Test func updateCheckDetectsSparkleFeedAndAppStoreApp() async throws {
    let fixture = try Fixture()
    let sparkle = try fixture.makeApp(
        at: "Applications/SparkleApp.app",
        bundleID: "com.example.sparkle",
        name: "SparkleApp",
        version: "1.0",
        extraInfo: ["SUFeedURL": "https://example.test/appcast.xml"]
    )
    let store = try fixture.makeApp(
        at: "Applications/StoreApp.app",
        bundleID: "com.example.store",
        name: "StoreApp",
        version: "1.0"
    )
    try fixture.writeFile("Applications/StoreApp.app/Contents/_MASReceipt", content: "receipt")
    fixture.configureCodesign()

    let appcast = Fixture.appcastXML(version: "2.1", url: "https://example.test/SparkleApp-2.1.app")
    fixture.http.setData(Data(appcast.utf8), for: "https://example.test/appcast.xml")
    let lookupJSON = #"{"results":[{"version":"3.0"}]}"#
    fixture.http.setData(Data(lookupJSON.utf8), for: "https://itunes.apple.com/lookup?bundleId=com.example.store&country=us")

    let service = LiveAppsService(environment: fixture.env)
    await service.loadApps()
    await service.checkUpdates()
    let updates = try #require(service.updates.value)

    let sparkleUpdate = try #require(updates.first { $0.app.id == sparkle.id })
    #expect(sparkleUpdate.newVersion == "2.1")
    #expect(!sparkleUpdate.fromAppStore)
    #expect(sparkleUpdate.state == .available)

    let storeUpdate = try #require(updates.first { $0.app.id == store.id })
    #expect(storeUpdate.newVersion == "3.0")
    #expect(storeUpdate.fromAppStore)
}


@MainActor
@Test func updateReplacesAppOnlyAfterSameTeamSignatureCheck() async throws {
    let fixture = try Fixture()
    let installed = try fixture.makeApp(
        at: "Applications/SparkleApp.app",
        bundleID: "com.example.sparkle",
        name: "SparkleApp",
        version: "1.0",
        extraInfo: ["SUFeedURL": "https://example.test/appcast.xml"]
    )
    try fixture.writeFile("Applications/SparkleApp.app/Contents/old-marker", content: "old")
    let downloaded = try fixture.makeApp(
        at: "Downloads/NewSparkle.app",
        bundleID: "com.example.sparkle",
        name: "SparkleApp",
        version: "2.0"
    )
    try fixture.writeFile("Downloads/NewSparkle.app/Contents/new-marker", content: "new")
    fixture.configureCodesign(teamByPath: [
        installed.url.path: "SAME123",
        downloaded.url.path: "SAME123",
    ])
    let appcast = Fixture.appcastXML(version: "2.0", url: "https://example.test/SparkleApp-2.0.app")
    fixture.http.setData(Data(appcast.utf8), for: "https://example.test/appcast.xml")
    fixture.http.setDownload(downloaded.url, for: "https://example.test/SparkleApp-2.0.app")

    let service = LiveAppsService(environment: fixture.env)
    await service.loadApps()
    await service.checkUpdates()
    await service.update([installed.id])

    let updates = try #require(service.updates.value)
    let row = try #require(updates.first { $0.app.id == installed.id })
    #expect(row.state == .done)
    #expect(BundleMetadataReader.read(at: installed.url)?.version == "2.0")
    #expect(FileManager.default.fileExists(atPath: installed.url.appendingPathComponent("Contents/new-marker").path))
    #expect(!FileManager.default.fileExists(atPath: installed.url.appendingPathComponent("Contents/old-marker").path))
    let backups = try FileManager.default.contentsOfDirectory(atPath: fixture.url("Applications").path)
        .filter { $0.contains(".awet-backup-") }
    #expect(backups.isEmpty)
    let apps = try #require(service.apps.value)
    #expect(apps.first { $0.id == installed.id }?.version == "2.0")
}

@MainActor
@Test func updateWithDifferentTeamIDNeverReplacesInstalledApp() async throws {
    let fixture = try Fixture()
    let installed = try fixture.makeApp(
        at: "Applications/SparkleApp.app",
        bundleID: "com.example.sparkle",
        name: "SparkleApp",
        version: "1.0",
        extraInfo: ["SUFeedURL": "https://example.test/appcast.xml"]
    )
    try fixture.writeFile("Applications/SparkleApp.app/Contents/old-marker", content: "old")
    let downloaded = try fixture.makeApp(
        at: "Downloads/NewSparkle.app",
        bundleID: "com.example.sparkle",
        name: "SparkleApp",
        version: "2.0"
    )
    fixture.configureCodesign(teamByPath: [
        installed.url.path: "SAME123",
        downloaded.url.path: "OTHERTEAM",
    ])
    let appcast = Fixture.appcastXML(version: "2.0", url: "https://example.test/SparkleApp-2.0.app")
    fixture.http.setData(Data(appcast.utf8), for: "https://example.test/appcast.xml")
    fixture.http.setDownload(downloaded.url, for: "https://example.test/SparkleApp-2.0.app")

    let service = LiveAppsService(environment: fixture.env)
    await service.loadApps()
    await service.checkUpdates()
    await service.update([installed.id])

    let updates = try #require(service.updates.value)
    let row = try #require(updates.first { $0.app.id == installed.id })
    if case .failed(let message) = row.state {
        #expect(!message.isEmpty)
    } else {
        Issue.record("expected failed state, got \(row.state)")
    }
    #expect(BundleMetadataReader.read(at: installed.url)?.version == "1.0")
    #expect(FileManager.default.fileExists(atPath: installed.url.appendingPathComponent("Contents/old-marker").path))
}

@MainActor
@Test func updateRestoresOldVersionWhenPostSwapStepFails() async throws {
    let fixture = try Fixture()
    let installed = try fixture.makeApp(
        at: "Applications/SparkleApp.app",
        bundleID: "com.example.sparkle",
        name: "SparkleApp",
        version: "1.0",
        extraInfo: ["SUFeedURL": "https://example.test/appcast.xml"]
    )
    try fixture.writeFile("Applications/SparkleApp.app/Contents/old-marker", content: "old")
    let downloaded = try fixture.makeApp(
        at: "Downloads/NewSparkle.app",
        bundleID: "com.example.sparkle",
        name: "SparkleApp",
        version: "2.0"
    )
    try fixture.writeFile("Downloads/NewSparkle.app/Contents/new-marker", content: "new")
    fixture.configureCodesign(
        teamByPath: [
            installed.url.path: "SAME123",
            downloaded.url.path: "SAME123",
        ],
        failingVerifyPaths: [installed.url.path]
    )
    let appcast = Fixture.appcastXML(version: "2.0", url: "https://example.test/SparkleApp-2.0.app")
    fixture.http.setData(Data(appcast.utf8), for: "https://example.test/appcast.xml")
    fixture.http.setDownload(downloaded.url, for: "https://example.test/SparkleApp-2.0.app")

    let service = LiveAppsService(environment: fixture.env)
    await service.loadApps()
    await service.checkUpdates()
    await service.update([installed.id])

    let updates = try #require(service.updates.value)
    let row = try #require(updates.first { $0.app.id == installed.id })
    if case .failed = row.state {
        // expected
    } else {
        Issue.record("expected failed state, got \(row.state)")
    }
    #expect(BundleMetadataReader.read(at: installed.url)?.version == "1.0")
    #expect(FileManager.default.fileExists(atPath: installed.url.appendingPathComponent("Contents/old-marker").path))
    #expect(!FileManager.default.fileExists(atPath: installed.url.appendingPathComponent("Contents/new-marker").path))
    let backups = try FileManager.default.contentsOfDirectory(atPath: fixture.url("Applications").path)
        .filter { $0.contains(".awet-backup-") }
    #expect(backups.isEmpty)
}

@MainActor
@Test func withoutInternetNothingIsCalledUpToDate() async throws {
    let fixture = try Fixture()
    try fixture.makeApp(
        at: "Applications/SparkleApp.app", bundleID: "com.example.sparkle", name: "SparkleApp", version: "1.0",
        extraInfo: ["SUFeedURL": "https://example.test/appcast.xml"])
    fixture.configureCodesign()
    let service = LiveAppsService(environment: fixture.env)
    await service.loadApps()

    fixture.http.isOffline = true
    await service.checkUpdates()
    guard case .failed = service.updates else {
        Issue.record("offline looks like up to date: \(service.updates)")
        return
    }

    fixture.http.isOffline = false
    let appcast = Fixture.appcastXML(version: "2.1", url: "https://example.test/SparkleApp-2.1.app")
    fixture.http.setData(Data(appcast.utf8), for: "https://example.test/appcast.xml")
    await service.checkUpdates()
    #expect(service.updates.value?.map(\.newVersion) == ["2.1"])

    // What was found before is still true without internet.
    fixture.http.isOffline = true
    await service.checkUpdates()
    #expect(service.updates.value?.map(\.newVersion) == ["2.1"])
}

@MainActor
@Test func aMakerWithoutAnAnswerIsNoFailure() async throws {
    let fixture = try Fixture()
    try fixture.makeApp(
        at: "Applications/SparkleApp.app", bundleID: "com.example.sparkle", name: "SparkleApp", version: "1.0",
        extraInfo: ["SUFeedURL": "https://example.test/gone.xml"])
    fixture.configureCodesign()
    let service = LiveAppsService(environment: fixture.env)
    await service.loadApps()
    await service.checkUpdates()
    #expect(service.updates.value?.isEmpty == true)
}
