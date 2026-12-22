import Testing
import Foundation
@testable import AwetEngine

@Suite(.serialized) final class DashboardChipSizeTests {
    private let fileManager = FileManager.default
    private var fixtureHome: URL!

    init() throws {
        fixtureHome = fileManager.temporaryDirectory
            .appendingPathComponent("DashboardChipSizeTests-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: fixtureHome, withIntermediateDirectories: true)
    }

    deinit {
        if let fixtureHome { try? fileManager.removeItem(at: fixtureHome) }
    }

    @Test func userCacheLeavesCachesOwnedByXcodeJunkAndAIToolsToThem() async throws {
        let caches = fixtureHome.appendingPathComponent("Library/Caches", isDirectory: true)
        let ownedByOtherCategories = [
            "com.apple.dt.Xcode",
            "org.swift.swiftpm",
            "com.anthropic.claudefordesktop",
        ]
        for name in ownedByOtherCategories + ["com.example.ordinary"] {
            let folder = caches.appendingPathComponent(name, isDirectory: true)
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(repeating: 0x11, count: 8_192).write(to: folder.appendingPathComponent("blob"))
        }

        let engine = ScanEngine(homeDirectory: fixtureHome)
        let userCache = await engine.scanCategory(.userCache)
        let paths = Set(userCache.items.map { $0.path })

        #expect(paths.contains(caches.appendingPathComponent("com.example.ordinary").path))
        for name in ownedByOtherCategories {
            #expect(!(paths.contains(caches.appendingPathComponent(name).path)), "User Cache must not repeat the \(name) row another category owns")
        }

        let xcodeJunk = await engine.scanCategory(.xcodeJunk)
        #expect(xcodeJunk.items.contains { $0.path == caches.appendingPathComponent("com.apple.dt.Xcode").path })
        #expect(xcodeJunk.items.contains { $0.path == caches.appendingPathComponent("org.swift.swiftpm").path })

        let aiApps = await engine.scanCategory(.aiApps)
        #expect(aiApps.items.contains { $0.path == caches.appendingPathComponent("com.anthropic.claudefordesktop").path })
    }

    @Test func userCacheKeepsSiblingFoldersThatOnlyShareAClaimedRootPrefix() async throws {
        let caches = fixtureHome.appendingPathComponent("Library/Caches", isDirectory: true)
        let sibling = caches.appendingPathComponent("com.apple.dt.XcodeJunk", isDirectory: true)
        try fileManager.createDirectory(at: sibling, withIntermediateDirectories: true)
        try Data(repeating: 0x22, count: 8_192).write(to: sibling.appendingPathComponent("blob"))

        let userCache = await ScanEngine(homeDirectory: fixtureHome).scanCategory(.userCache)

        #expect(userCache.items.contains { $0.path == sibling.path }, "Only the exact claimed root belongs to another category; a look-alike sibling stays in User Cache")
    }

    @Test func systemJunkLeavesLogsTheAIToolsCategoryOwnsToIt() async throws {
        let logs = fixtureHome.appendingPathComponent("Library/Logs", isDirectory: true)
        let claudeLogs = logs.appendingPathComponent("Claude", isDirectory: true)
        let ordinaryLogs = logs.appendingPathComponent("com.example.app", isDirectory: true)
        for folder in [claudeLogs, ordinaryLogs] {
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(repeating: 0x44, count: 8_192).write(to: folder.appendingPathComponent("out.log"))
        }
        let claimed = claudeLogs.resolvingSymlinksInPath().path
        let ordinary = ordinaryLogs.resolvingSymlinksInPath().path

        let engine = ScanEngine(homeDirectory: fixtureHome, tmpRoots: [])
        let aiApps = await engine.scanCategory(.aiApps)
        #expect(aiApps.items.contains { $0.path == claimed })

        let systemJunk = await engine.scanCategory(.systemJunk)
        let paths = Set(systemJunk.items.map { $0.path })
        #expect(paths.contains(ordinary), "Ordinary logs stay in System Junk")
        #expect(!(paths.contains(claimed)), "System Junk must not repeat the Claude log folder the AI tools category owns")
    }

    @Test func systemJunkKeepsLogFoldersThatOnlyShareTheClaudePrefix() async throws {
        let logs = fixtureHome.appendingPathComponent("Library/Logs", isDirectory: true)
        let lookAlike = logs.appendingPathComponent("ClaudeHelper", isDirectory: true)
        try fileManager.createDirectory(at: lookAlike, withIntermediateDirectories: true)
        try Data(repeating: 0x55, count: 8_192).write(to: lookAlike.appendingPathComponent("out.log"))

        let systemJunk = await ScanEngine(homeDirectory: fixtureHome, tmpRoots: []).scanCategory(.systemJunk)

        #expect(systemJunk.items.contains { $0.path == lookAlike.resolvingSymlinksInPath().path }, "Only the exact folder AI tools claims is left to it")
    }

    @Test func systemJunkTotalMatchesTheRowsItKeeps() async throws {
        let logs = fixtureHome.appendingPathComponent("Library/Logs", isDirectory: true)
        for name in ["Claude", "com.example.app"] {
            let folder = logs.appendingPathComponent(name, isDirectory: true)
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(repeating: 0x66, count: 8_192).write(to: folder.appendingPathComponent("out.log"))
        }

        let systemJunk = await ScanEngine(homeDirectory: fixtureHome, tmpRoots: []).scanCategory(.systemJunk)

        #expect((systemJunk.totalSize) == (systemJunk.items.reduce(Int64(0)) { $0 + $1.size }), "The category total must be the rows it lists")
    }

    @Test func userCacheTotalMatchesTheRowsItKeeps() async throws {
        let caches = fixtureHome.appendingPathComponent("Library/Caches", isDirectory: true)
        for name in ["com.apple.dt.Xcode", "com.example.ordinary", "com.example.second"] {
            let folder = caches.appendingPathComponent(name, isDirectory: true)
            try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data(repeating: 0x33, count: 8_192).write(to: folder.appendingPathComponent("blob"))
        }

        let userCache = await ScanEngine(homeDirectory: fixtureHome).scanCategory(.userCache)

        #expect((userCache.items.count) == (2))
        #expect((userCache.totalSize) == (userCache.items.reduce(0) { $0 + $1.size }))
        #expect(!(userCache.items.contains { $0.path == caches.appendingPathComponent("com.apple.dt.Xcode").path }))
    }
}
