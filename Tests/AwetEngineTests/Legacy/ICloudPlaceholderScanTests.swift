import Testing
import Foundation
@testable import AwetEngine

@Suite(.serialized) final class ICloudPlaceholderScanTests {
    private let fileManager = FileManager.default
    private var fixtureHome: URL!
    private let keys = [
        ScanEngine.treatICloudPlaceholdersAsFilesKey,
        "settings.cleaning.largeFileThreshold",
        "settings.cleaning.largeFileExcludedFolders",
    ]
    private var saved: [String: Any] = [:]

    init() throws {
        for key in keys { saved[key] = UserDefaults.standard.object(forKey: key) }
        fixtureHome = fileManager.temporaryDirectory
            .appendingPathComponent("ICloudPlaceholderScanTests-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: fixtureHome, withIntermediateDirectories: true)
    }

    deinit {
        if let fixtureHome { try? fileManager.removeItem(at: fixtureHome) }
        for key in keys {
            if let value = saved[key] {
                UserDefaults.standard.set(value, forKey: key)
            } else {
                UserDefaults.standard.removeObject(forKey: key)
            }
        }
    }

    @Test func placeholdersAreSkippedUnlessTheSettingCountsThem() {
        #expect((ScanEngine.treatICloudPlaceholdersAsFilesKey) == ("settings.cleaning.treatICloudPlaceholdersAsFiles"))

        #expect(!(ScanEngine.includesFile(isUbiquitous: true, downloadingStatus: .notDownloaded, treatICloudPlaceholdersAsFiles: false)))
        #expect(ScanEngine.includesFile(isUbiquitous: true, downloadingStatus: .notDownloaded, treatICloudPlaceholdersAsFiles: true))
    }

    @Test func localAndDownloadedFilesAlwaysCount() {
        for treat in [false, true] {
            #expect(ScanEngine.includesFile(isUbiquitous: nil, downloadingStatus: nil, treatICloudPlaceholdersAsFiles: treat))
            #expect(ScanEngine.includesFile(isUbiquitous: false, downloadingStatus: nil, treatICloudPlaceholdersAsFiles: treat))
            #expect(ScanEngine.includesFile(isUbiquitous: true, downloadingStatus: .current, treatICloudPlaceholdersAsFiles: treat))
            #expect(ScanEngine.includesFile(isUbiquitous: true, downloadingStatus: .downloaded, treatICloudPlaceholdersAsFiles: treat))
        }
    }

    @Test func largeFileScanKeepsLocalFilesInBothModes() async throws {
        let downloads = fixtureHome.appendingPathComponent("Downloads", isDirectory: true)
        try fileManager.createDirectory(at: downloads, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 2 * 1024 * 1024 + 1).write(to: downloads.appendingPathComponent("local.bin"))
        UserDefaults.standard.set(1, forKey: "settings.cleaning.largeFileThreshold")
        UserDefaults.standard.removeObject(forKey: "settings.cleaning.largeFileExcludedFolders")

        for treat in [false, true] {
            UserDefaults.standard.set(treat, forKey: ScanEngine.treatICloudPlaceholdersAsFilesKey)
            let result = await ScanEngine(homeDirectory: fixtureHome).scanCategory(.largeFiles)
            #expect((result.items.map(\.name)) == (["local.bin"]), "treatICloudPlaceholdersAsFiles = \(treat)")
        }
    }
}
