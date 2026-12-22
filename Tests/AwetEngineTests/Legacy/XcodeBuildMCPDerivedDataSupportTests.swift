import Testing
import Foundation
@testable import AwetEngine

@Suite(.serialized) final class XcodeBuildMCPDerivedDataSupportTests {
    @Test func xcodeJunkIncludesManagedDerivedDataForEachWorkspace() async throws {
        try await assertXcodeJunkIncludesManagedDerivedDataForEachWorkspace(tool: "XcodeBuildMCP")
    }

    @Test func xcodeJunkIncludesMobileBuildMCPDerivedDataForEachWorkspace() async throws {
        try await assertXcodeJunkIncludesManagedDerivedDataForEachWorkspace(tool: "MobileBuildMCP")
    }

    private func assertXcodeJunkIncludesManagedDerivedDataForEachWorkspace(tool: String) async throws {
        let fileManager = FileManager.default
        let temporaryHome = fileManager.temporaryDirectory
            .appendingPathComponent("PureMac-XcodeBuildMCP-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: temporaryHome) }

        let workspaceRoot = temporaryHome
            .appendingPathComponent("Library/Developer/\(tool)/workspaces/PureMac-59316969cafe", isDirectory: true)
        let derivedData = workspaceRoot.appendingPathComponent("DerivedData", isDirectory: true)
        let logs = workspaceRoot.appendingPathComponent("logs", isDirectory: true)
        let outsideDirectory = temporaryHome.appendingPathComponent("outside", isDirectory: true)
        let symlinkedDerivedData = temporaryHome
            .appendingPathComponent("Library/Developer/\(tool)/workspaces/Symlinked-111111111111/DerivedData")
        try fileManager.createDirectory(at: derivedData, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: logs, withIntermediateDirectories: true)
        try fileManager.createDirectory(
            at: symlinkedDerivedData.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try fileManager.createDirectory(at: outsideDirectory, withIntermediateDirectories: true)
        try fileManager.createSymbolicLink(at: symlinkedDerivedData, withDestinationURL: outsideDirectory)
        try Data(repeating: 0xAB, count: 4_096)
            .write(to: derivedData.appendingPathComponent("build-product"))
        try Data(repeating: 0xCD, count: 4_096)
            .write(to: logs.appendingPathComponent("build.log"))
        try Data(repeating: 0xEF, count: 4_096)
            .write(to: outsideDirectory.appendingPathComponent("must-not-be-scanned"))

        let engine = ScanEngine(homeDirectory: temporaryHome)
        let result = await engine.scanCategory(.xcodeJunk)

        let expectedPath = derivedData.resolvingSymlinksInPath().path
        let item = try #require(
            result.items.first {
                URL(fileURLWithPath: $0.path).resolvingSymlinksInPath().path == expectedPath
            },
            "Expected \(expectedPath); scanned: \(result.items.map(\.path))"
        )
        #expect((item.name) == ("\(tool): PureMac"))
        #expect(!(item.isSelected))
        #expect(!(result.items.contains { $0.path == logs.path }))
        #expect(!(result.items.contains { $0.path == symlinkedDerivedData.path }))
    }

    @Test func symlinkedXcodeBuildMCPRootIsNotScanned() async throws {
        let fileManager = FileManager.default
        let temporaryHome = fileManager.temporaryDirectory
            .appendingPathComponent("PureMac-XcodeBuildMCP-RootLink-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: temporaryHome) }

        let externalRoot = temporaryHome
            .appendingPathComponent("Library/Application Support/FakeXcodeBuildMCP", isDirectory: true)
        let externalDerivedData = externalRoot
            .appendingPathComponent("workspaces/Foreign-222222222222/DerivedData", isDirectory: true)
        let developerDirectory = temporaryHome
            .appendingPathComponent("Library/Developer", isDirectory: true)
        let managedRoot = developerDirectory.appendingPathComponent("XcodeBuildMCP", isDirectory: true)
        try fileManager.createDirectory(at: externalDerivedData, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: developerDirectory, withIntermediateDirectories: true)
        try fileManager.createSymbolicLink(at: managedRoot, withDestinationURL: externalRoot)
        try Data(repeating: 0xAA, count: 4_096)
            .write(to: externalDerivedData.appendingPathComponent("foreign-data"))

        let result = await ScanEngine(homeDirectory: temporaryHome).scanCategory(.xcodeJunk)

        #expect(!(result.items.contains { $0.name.hasPrefix("XcodeBuildMCP:") }))
    }

    @Test func cleaningRejectsManagedPathWhoseRootResolvesOutsideManagedStorage() async throws {
        let fileManager = FileManager.default
        let temporaryHome = fileManager.temporaryDirectory
            .appendingPathComponent("PureMac-XcodeBuildMCP-CleanRootLink-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: temporaryHome) }

        let externalRoot = temporaryHome
            .appendingPathComponent("Library/Application Support/FakeXcodeBuildMCP", isDirectory: true)
        let externalDerivedData = externalRoot
            .appendingPathComponent("workspaces/Foreign-222222222222/DerivedData", isDirectory: true)
        let developerDirectory = temporaryHome
            .appendingPathComponent("Library/Developer", isDirectory: true)
        let managedRoot = developerDirectory.appendingPathComponent("XcodeBuildMCP", isDirectory: true)
        let apparentDerivedData = managedRoot
            .appendingPathComponent("workspaces/Foreign-222222222222/DerivedData", isDirectory: true)
        try fileManager.createDirectory(at: externalDerivedData, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: developerDirectory, withIntermediateDirectories: true)
        try fileManager.createSymbolicLink(at: managedRoot, withDestinationURL: externalRoot)
        try Data(repeating: 0xBB, count: 4_096)
            .write(to: externalDerivedData.appendingPathComponent("foreign-data"))

        let item = CleanableItem(
            name: "XcodeBuildMCP: Foreign",
            path: apparentDerivedData.path,
            size: 4_096,
            category: .xcodeJunk,
            isSelected: true,
            lastModified: nil
        )
        let result = await CleaningEngine(homeDirectory: temporaryHome)
            .cleanItems([item]) { _ in }

        #expect((result.itemsCleaned) == (0))
        #expect(fileManager.fileExists(atPath: externalDerivedData.path))
    }

    @Test func xcodeJunkIncludesLegacySharedDerivedData() async throws {
        let fileManager = FileManager.default
        let temporaryHome = fileManager.temporaryDirectory
            .appendingPathComponent("PureMac-XcodeBuildMCP-Legacy-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: temporaryHome) }

        let legacyDerivedData = temporaryHome
            .appendingPathComponent("Library/Developer/XcodeBuildMCP/DerivedData", isDirectory: true)
        try fileManager.createDirectory(at: legacyDerivedData, withIntermediateDirectories: true)
        try Data(repeating: 0xEF, count: 4_096)
            .write(to: legacyDerivedData.appendingPathComponent("legacy-build-product"))

        let result = await ScanEngine(homeDirectory: temporaryHome).scanCategory(.xcodeJunk)
        let expectedPath = legacyDerivedData.resolvingSymlinksInPath().path
        let item = try #require(result.items.first {
            URL(fileURLWithPath: $0.path).resolvingSymlinksInPath().path == expectedPath
        })

        #expect((item.name) == ("XcodeBuildMCP: Legacy DerivedData"))
        #expect(!(item.isSelected))
    }

    @Test func trashedManagedDerivedDataIsNotCountedAsFreedSpace() async throws {
        let fileManager = FileManager.default
        let temporaryHome = fileManager.temporaryDirectory
            .appendingPathComponent("PureMac-XcodeBuildMCP-TrashFreed-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: temporaryHome) }

        let managedRoot = temporaryHome
            .appendingPathComponent("Library/Developer/XcodeBuildMCP", isDirectory: true)
        let derivedData = managedRoot.appendingPathComponent("DerivedData", isDirectory: true)
        try fileManager.createDirectory(at: derivedData, withIntermediateDirectories: true)
        try Data(repeating: 0xAB, count: 4_096)
            .write(to: derivedData.appendingPathComponent("build-product"))

        let scan = await ScanEngine(homeDirectory: temporaryHome).scanCategory(.xcodeJunk)
        let item = try #require(scan.items.first { $0.name == "XcodeBuildMCP: Legacy DerivedData" })
        let result = await CleaningEngine(homeDirectory: temporaryHome).cleanItems([item]) { _ in }

        #expect((result.itemsCleaned) == (1))
        #expect(result.errors.isEmpty, "\(result.errors)")
        let trashedPath = try #require(result.trashedPaths.first)
        #expect(fileManager.fileExists(atPath: trashedPath))
        #expect((result.freedSpace) == (0), "The bundle sits in the Trash; its bytes are only freed when the Trash is emptied")
        try? fileManager.removeItem(atPath: trashedPath)
    }

    @Test func cleaningLegacySharedDerivedDataMovesToTrashWithoutWorkspaceLock() async throws {
        let fileManager = FileManager.default
        let temporaryHome = fileManager.temporaryDirectory
            .appendingPathComponent("PureMac-XcodeBuildMCP-LegacyClean-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: temporaryHome) }

        let managedRoot = temporaryHome
            .appendingPathComponent("Library/Developer/XcodeBuildMCP", isDirectory: true)
        let legacyDerivedData = managedRoot.appendingPathComponent("DerivedData", isDirectory: true)
        try fileManager.createDirectory(at: legacyDerivedData, withIntermediateDirectories: true)
        try Data(repeating: 0xEF, count: 4_096)
            .write(to: legacyDerivedData.appendingPathComponent("legacy-build-product"))

        let scan = await ScanEngine(homeDirectory: temporaryHome).scanCategory(.xcodeJunk)
        let item = try #require(scan.items.first { $0.name == "XcodeBuildMCP: Legacy DerivedData" })
        let result = await CleaningEngine(homeDirectory: temporaryHome).cleanItems([item]) { _ in }

        #expect((result.itemsCleaned) == (1))
        #expect(result.errors.isEmpty)
        #expect(!(fileManager.fileExists(atPath: legacyDerivedData.path)))
        #expect(!(fileManager.fileExists(atPath: managedRoot.appendingPathComponent("locks").path)))
        let trashedPath = try #require(result.trashedPaths.first)
        #expect(fileManager.fileExists(atPath: trashedPath))
        try? fileManager.removeItem(atPath: trashedPath)
    }

    @Test func cleaningManagedDerivedDataLeavesWorkspaceStateIntact() async throws {
        try await assertCleaningManagedDerivedDataLeavesWorkspaceStateIntact(tool: "XcodeBuildMCP")
    }

    @Test func cleaningMobileBuildMCPDerivedDataLeavesWorkspaceStateIntact() async throws {
        try await assertCleaningManagedDerivedDataLeavesWorkspaceStateIntact(tool: "MobileBuildMCP")
    }

    @Test func workspaceManagedDerivedDataTrashedCountsNoFreedSpace() async throws {
        let fileManager = FileManager.default
        let temporaryHome = fileManager.temporaryDirectory
            .appendingPathComponent("PureMac-XcodeBuildMCP-WorkspaceFreed-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: temporaryHome) }

        let workspaceRoot = temporaryHome
            .appendingPathComponent("Library/Developer/XcodeBuildMCP/workspaces/PureMac-59316969cafe", isDirectory: true)
        let derivedData = workspaceRoot.appendingPathComponent("DerivedData", isDirectory: true)
        let logs = workspaceRoot.appendingPathComponent("logs", isDirectory: true)
        try fileManager.createDirectory(at: derivedData, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: logs, withIntermediateDirectories: true)
        try Data(repeating: 0xAB, count: 4_096)
            .write(to: derivedData.appendingPathComponent("build-product"))
        try Data(repeating: 0xCD, count: 256).write(to: logs.appendingPathComponent("build.log"))

        let scan = await ScanEngine(homeDirectory: temporaryHome).scanCategory(.xcodeJunk)
        let item = try #require(scan.items.first { $0.name == "XcodeBuildMCP: PureMac" })
        let result = await CleaningEngine(homeDirectory: temporaryHome).cleanItems([item]) { _ in }

        #expect((result.itemsCleaned) == (1))
        #expect(!(fileManager.fileExists(atPath: derivedData.path)))
        #expect((result.freedSpace) == (0))
        #expect((result.trashedPaths.count) == (1))
        #expect(fileManager.fileExists(atPath: logs.appendingPathComponent("build.log").path))
        #expect(!(fileManager.fileExists(atPath: workspaceRoot.appendingPathComponent("locks/filesystem-lifecycle.lock").path)))
        if let trashedPath = result.trashedPaths.first {
            try? fileManager.removeItem(atPath: trashedPath)
        }
    }

    @Test func ordinaryXcodeDerivedDataStillCountsAsFreedSpace() async throws {
        let fileManager = FileManager.default
        let temporaryHome = fileManager.temporaryDirectory
            .appendingPathComponent("PureMac-Xcode-DerivedDataFreed-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: temporaryHome) }

        let derivedDataRoot = temporaryHome.appendingPathComponent("Library/Developer/Xcode/DerivedData", isDirectory: true)
        let derivedData = derivedDataRoot.appendingPathComponent("Project-abc123", isDirectory: true)
        try fileManager.createDirectory(at: derivedData, withIntermediateDirectories: true)
        try Data(repeating: 0xEF, count: 4_096).write(to: derivedData.appendingPathComponent("build-product"))

        let scan = await ScanEngine(homeDirectory: temporaryHome).scanCategory(.xcodeJunk)
        let item = try #require(scan.items.first { $0.path == derivedDataRoot.path })
        #expect(!(XcodeBuildMCPDerivedDataSupport.isManagedDerivedDataPath(item.path, homeDirectory: temporaryHome)))

        let result = await CleaningEngine(homeDirectory: temporaryHome).cleanItems([item]) { _ in }

        #expect((result.itemsCleaned) == (1))
        #expect(!(fileManager.fileExists(atPath: derivedDataRoot.path)))
        #expect((result.freedSpace) == (item.size))
        #expect(result.trashedPaths.isEmpty)
    }

    @Test func mixedBatchFreesOnlyTheUnlinkedBytes() async throws {
        let fileManager = FileManager.default
        let temporaryHome = fileManager.temporaryDirectory
            .appendingPathComponent("PureMac-Xcode-MixedFreed-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: temporaryHome) }

        let managed = temporaryHome.appendingPathComponent("Library/Developer/XcodeBuildMCP/DerivedData", isDirectory: true)
        let ordinaryRoot = temporaryHome.appendingPathComponent("Library/Developer/Xcode/DerivedData", isDirectory: true)
        let ordinary = ordinaryRoot.appendingPathComponent("Project-abc123", isDirectory: true)
        try fileManager.createDirectory(at: managed, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: ordinary, withIntermediateDirectories: true)
        try Data(repeating: 0x11, count: 4_096).write(to: managed.appendingPathComponent("managed"))
        try Data(repeating: 0x22, count: 4_096).write(to: ordinary.appendingPathComponent("ordinary"))

        let scan = await ScanEngine(homeDirectory: temporaryHome).scanCategory(.xcodeJunk)
        let managedItem = try #require(scan.items.first { $0.path == managed.path })
        let ordinaryItem = try #require(scan.items.first { $0.path == ordinaryRoot.path })
        let result = await CleaningEngine(homeDirectory: temporaryHome)
            .cleanItems([managedItem, ordinaryItem]) { _ in }

        #expect((result.itemsCleaned) == (2))
        #expect((result.freedSpace) == (ordinaryItem.size))
        #expect((result.trashedPaths.count) == (1))
        for trashedPath in result.trashedPaths {
            try? fileManager.removeItem(atPath: trashedPath)
        }
    }

    private func assertCleaningManagedDerivedDataLeavesWorkspaceStateIntact(tool: String) async throws {
        let fileManager = FileManager.default
        let temporaryHome = fileManager.temporaryDirectory
            .appendingPathComponent("PureMac-XcodeBuildMCP-Clean-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: temporaryHome) }

        let workspaceRoot = temporaryHome
            .appendingPathComponent("Library/Developer/\(tool)/workspaces/PureMac-59316969cafe", isDirectory: true)
        let derivedData = workspaceRoot.appendingPathComponent("DerivedData", isDirectory: true)
        let preservedDirectories = ["logs", "state", "locks", "result-bundles", "test-products"].map {
            workspaceRoot.appendingPathComponent($0, isDirectory: true)
        }
        try fileManager.createDirectory(at: derivedData, withIntermediateDirectories: true)
        for directory in preservedDirectories {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data(repeating: 0xCD, count: 256)
                .write(to: directory.appendingPathComponent("must-survive"))
        }
        try Data(repeating: 0xAB, count: 4_096)
            .write(to: derivedData.appendingPathComponent("build-product"))

        let scan = await ScanEngine(homeDirectory: temporaryHome).scanCategory(.xcodeJunk)
        let item = try #require(scan.items.first { $0.name == "\(tool): PureMac" })
        let result = await CleaningEngine(homeDirectory: temporaryHome)
            .cleanItems([item]) { _ in }

        #expect((result.itemsCleaned) == (1))
        #expect(!(fileManager.fileExists(atPath: derivedData.path)))
        #expect((result.trashedPaths.count) == (1))
        let trashedPath = try #require(result.trashedPaths.first)
        #expect(fileManager.fileExists(atPath: trashedPath))
        #expect(trashedPath.hasPrefix(
                fileManager.homeDirectoryForCurrentUser
                    .appendingPathComponent(".Trash", isDirectory: true)
                    .path + "/"
            ))
        try? fileManager.removeItem(atPath: trashedPath)
        for directory in preservedDirectories {
            #expect(fileManager.fileExists(atPath: directory.appendingPathComponent("must-survive").path))
        }
    }

    @Test func managedDerivedDataSafetyOnlyAllowsDerivedDataDirectories() {
        let home = URL(fileURLWithPath: "/Users/tester", isDirectory: true)
        let managedRoot = "/Users/tester/Library/Developer/XcodeBuildMCP"

        #expect(XcodeBuildMCPDerivedDataSupport.isManagedDerivedDataPath(
            "\(managedRoot)/workspaces/PureMac-59316969cafe/DerivedData",
            homeDirectory: home
        ))
        #expect(XcodeBuildMCPDerivedDataSupport.isManagedDerivedDataPath(
            "\(managedRoot)/DerivedData",
            homeDirectory: home
        ))
        #expect(!(XcodeBuildMCPDerivedDataSupport.isManagedDerivedDataPath(
            "\(managedRoot)/workspaces/PureMac-59316969cafe/logs",
            homeDirectory: home
        )))
        #expect(!(XcodeBuildMCPDerivedDataSupport.isManagedDerivedDataPath(
            "\(managedRoot)/workspaces/PureMac-59316969cafe",
            homeDirectory: home
        )))
        #expect(!(XcodeBuildMCPDerivedDataSupport.isManagedDerivedDataPath(
            "\(managedRoot)-backup/workspaces/PureMac-59316969cafe/DerivedData",
            homeDirectory: home
        )))
        #expect(XcodeBuildMCPDerivedDataSupport.isManagedDerivedDataPath(
            "/Users/tester/Library/Developer/MobileBuildMCP/workspaces/PureMac-59316969cafe/DerivedData",
            homeDirectory: home
        ))
        #expect(!(XcodeBuildMCPDerivedDataSupport.isManagedDerivedDataPath(
            "/Users/tester/Library/Developer/MobileBuildMCP/workspaces/PureMac-59316969cafe/logs",
            homeDirectory: home
        )))
    }

    @Test func symlinkedHomeScanOutputCanStillBeCleaned() async throws {
        let fileManager = FileManager.default
        let container = fileManager.temporaryDirectory
            .appendingPathComponent("PureMac-XcodeBuildMCP-HomeLink-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: container) }

        let realHome = container.appendingPathComponent("real-home", isDirectory: true)
        let linkedHome = container.appendingPathComponent("linked-home", isDirectory: true)
        let derivedData = realHome
            .appendingPathComponent("Library/Developer/XcodeBuildMCP/workspaces/PureMac-59316969cafe/DerivedData", isDirectory: true)
        try fileManager.createDirectory(at: derivedData, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: container, withIntermediateDirectories: true)
        try fileManager.createSymbolicLink(at: linkedHome, withDestinationURL: realHome)
        try Data(repeating: 0xA1, count: 4_096)
            .write(to: derivedData.appendingPathComponent("build-product"))

        let scan = await ScanEngine(homeDirectory: linkedHome).scanCategory(.xcodeJunk)
        let item = try #require(scan.items.first { $0.name == "XcodeBuildMCP: PureMac" })
        let result = await CleaningEngine(homeDirectory: linkedHome).cleanItems([item]) { _ in }

        #expect((result.itemsCleaned) == (1))
        #expect(result.errors.isEmpty)
        #expect(!(fileManager.fileExists(atPath: derivedData.path)))
    }

    @Test func cleaningRejectsDerivedDataSymlinkToAnotherManagedWorkspace() async throws {
        let fileManager = FileManager.default
        let temporaryHome = fileManager.temporaryDirectory
            .appendingPathComponent("PureMac-XcodeBuildMCP-ManagedLink-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: temporaryHome) }

        let workspaces = temporaryHome
            .appendingPathComponent("Library/Developer/XcodeBuildMCP/workspaces", isDirectory: true)
        let sourceWorkspace = workspaces.appendingPathComponent("Source-111111111111", isDirectory: true)
        let targetDerivedData = workspaces
            .appendingPathComponent("Target-222222222222/DerivedData", isDirectory: true)
        let apparentDerivedData = sourceWorkspace.appendingPathComponent("DerivedData", isDirectory: true)
        try fileManager.createDirectory(at: sourceWorkspace, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: targetDerivedData, withIntermediateDirectories: true)
        try Data(repeating: 0xB2, count: 4_096)
            .write(to: targetDerivedData.appendingPathComponent("must-survive"))
        try fileManager.createSymbolicLink(at: apparentDerivedData, withDestinationURL: targetDerivedData)

        let item = CleanableItem(
            name: "XcodeBuildMCP: Source",
            path: apparentDerivedData.path,
            size: 4_096,
            category: .xcodeJunk,
            isSelected: true,
            lastModified: nil
        )
        let result = await CleaningEngine(homeDirectory: temporaryHome).cleanItems([item]) { _ in }

        #expect((result.itemsCleaned) == (0))
        #expect(!(result.skippedPaths.isEmpty))
        #expect(fileManager.fileExists(atPath: targetDerivedData.appendingPathComponent("must-survive").path))
    }

    @Test func administratorCleaningNeverEscalatesManagedDerivedData() async throws {
        let fileManager = FileManager.default
        let temporaryHome = fileManager.temporaryDirectory
            .appendingPathComponent("PureMac-XcodeBuildMCP-NoAdmin-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: temporaryHome) }

        let derivedData = temporaryHome
            .appendingPathComponent("Library/Developer/XcodeBuildMCP/workspaces/PureMac-59316969cafe/DerivedData", isDirectory: true)
        let marker = derivedData.appendingPathComponent("must-survive")
        try fileManager.createDirectory(at: derivedData, withIntermediateDirectories: true)
        try Data(repeating: 0xC3, count: 4_096).write(to: marker)
        let item = CleanableItem(
            name: "XcodeBuildMCP: PureMac",
            path: derivedData.path,
            size: 4_096,
            category: .xcodeJunk,
            isSelected: true,
            lastModified: nil
        )

        let result = await CleaningEngine(homeDirectory: temporaryHome)
            .cleanWithAdminPrivileges(items: [item])

        #expect((result.itemsCleaned) == (0))
        #expect(fileManager.fileExists(atPath: marker.path))
    }

    @Test func cleaningSkipsDerivedDataWhenLifecycleLockIsHeld() async throws {
        try await assertCleaningSkipsDerivedDataWhenLifecycleLockIsHeld(tool: "XcodeBuildMCP")
    }

    @Test func cleaningSkipsMobileBuildMCPDerivedDataWhenLifecycleLockIsHeld() async throws {
        try await assertCleaningSkipsDerivedDataWhenLifecycleLockIsHeld(tool: "MobileBuildMCP")
    }

    private func assertCleaningSkipsDerivedDataWhenLifecycleLockIsHeld(tool: String) async throws {
        let fileManager = FileManager.default
        let temporaryHome = fileManager.temporaryDirectory
            .appendingPathComponent("PureMac-XcodeBuildMCP-Lock-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: temporaryHome) }

        let workspaceRoot = temporaryHome
            .appendingPathComponent("Library/Developer/\(tool)/workspaces/PureMac-59316969cafe", isDirectory: true)
        let derivedData = workspaceRoot.appendingPathComponent("DerivedData", isDirectory: true)
        let lockDir = workspaceRoot
            .appendingPathComponent("locks/filesystem-lifecycle.lock", isDirectory: true)
        try fileManager.createDirectory(at: derivedData, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: lockDir, withIntermediateDirectories: true)
        try Data(repeating: 0xAB, count: 4_096)
            .write(to: derivedData.appendingPathComponent("build-product"))

        let nowMs = Date().timeIntervalSince1970 * 1000
        let owner: [String: Any] = [
            "token": UUID().uuidString,
            "pid": Int(getpid()),
            "purpose": "filesystem-lifecycle",
            "acquiredAtMs": nowMs,
            "expiresAtMs": nowMs + 600_000,
        ]
        let ownerData = try JSONSerialization.data(withJSONObject: owner)
        try ownerData.write(to: lockDir.appendingPathComponent("owner.json"))

        let item = CleanableItem(
            name: "\(tool): PureMac",
            path: derivedData.path,
            size: 4_096,
            category: .xcodeJunk,
            isSelected: true,
            lastModified: nil
        )
        let result = await CleaningEngine(homeDirectory: temporaryHome)
            .cleanItems([item]) { _ in }

        #expect((result.itemsCleaned) == (0))
        #expect(!(result.errors.isEmpty))
        #expect(fileManager.fileExists(atPath: derivedData.appendingPathComponent("build-product").path))
    }

    @Test func lifecycleLockDetectionMatchesXcodeBuildMCPOwnerFile() throws {
        let fileManager = FileManager.default
        let temporaryHome = fileManager.temporaryDirectory
            .appendingPathComponent("PureMac-XcodeBuildMCP-LockDetect-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: temporaryHome) }

        let derivedData = temporaryHome
            .appendingPathComponent("Library/Developer/XcodeBuildMCP/workspaces/PureMac-59316969cafe/DerivedData", isDirectory: true)
        let lockDir = temporaryHome
            .appendingPathComponent(
                "Library/Developer/XcodeBuildMCP/workspaces/PureMac-59316969cafe/locks/filesystem-lifecycle.lock",
                isDirectory: true
            )
        try fileManager.createDirectory(at: derivedData, withIntermediateDirectories: true)

        #expect(!(XcodeBuildMCPDerivedDataSupport.isLifecycleLockHeld(
                forManagedDerivedDataPath: derivedData.path,
                homeDirectory: temporaryHome,
                fileManager: fileManager,
                isProcessAlive: { _ in false }
            )))

        try fileManager.createDirectory(at: lockDir, withIntermediateDirectories: true)
        // A fresh lock directory without owner.json is treated as held — same
        // conservative stance XcodeBuildMCP takes within the lease window.
        #expect(XcodeBuildMCPDerivedDataSupport.isLifecycleLockHeld(
                forManagedDerivedDataPath: derivedData.path,
                homeDirectory: temporaryHome,
                fileManager: fileManager,
                isProcessAlive: { _ in false }
            ))

        let nowMs = Date().timeIntervalSince1970 * 1000
        let expiredOwner: [String: Any] = [
            "token": "abc",
            "pid": 4242,
            "purpose": "purge",
            "acquiredAtMs": nowMs - 1_200_000,
            "expiresAtMs": nowMs - 600_000,
        ]
        try JSONSerialization.data(withJSONObject: expiredOwner)
            .write(to: lockDir.appendingPathComponent("owner.json"))

        #expect(!(XcodeBuildMCPDerivedDataSupport.isLifecycleLockHeld(
                forManagedDerivedDataPath: derivedData.path,
                homeDirectory: temporaryHome,
                fileManager: fileManager,
                isProcessAlive: { _ in false }
            )))

        let liveOwner: [String: Any] = [
            "token": "def",
            "pid": 4242,
            "purpose": "purge",
            "acquiredAtMs": nowMs,
            "expiresAtMs": nowMs + 60_000,
        ]
        try JSONSerialization.data(withJSONObject: liveOwner)
            .write(to: lockDir.appendingPathComponent("owner.json"))

        #expect(XcodeBuildMCPDerivedDataSupport.isLifecycleLockHeld(
                forManagedDerivedDataPath: derivedData.path,
                homeDirectory: temporaryHome,
                fileManager: fileManager,
                isProcessAlive: { _ in false }
            ))
    }

    @Test func lifecycleLockAcquisitionIsExclusive() throws {
        let fileManager = FileManager.default
        let temporaryHome = fileManager.temporaryDirectory
            .appendingPathComponent("PureMac-XcodeBuildMCP-LockAcquire-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: temporaryHome) }

        let derivedData = temporaryHome
            .appendingPathComponent(
                "Library/Developer/XcodeBuildMCP/workspaces/PureMac-59316969cafe/DerivedData",
                isDirectory: true
            )
        try fileManager.createDirectory(at: derivedData, withIntermediateDirectories: true)

        let first = XcodeBuildMCPDerivedDataSupport.acquireLifecycleLock(
            forManagedDerivedDataPath: derivedData.path,
            homeDirectory: temporaryHome,
            fileManager: fileManager
        )
        #expect((first) != nil)
        #expect(XcodeBuildMCPDerivedDataSupport.isLifecycleLockHeld(
                forManagedDerivedDataPath: derivedData.path,
                homeDirectory: temporaryHome,
                fileManager: fileManager
            ))

        let second = XcodeBuildMCPDerivedDataSupport.acquireLifecycleLock(
            forManagedDerivedDataPath: derivedData.path,
            homeDirectory: temporaryHome,
            fileManager: fileManager
        )
        #expect((second) == nil)

        if let first {
            XcodeBuildMCPDerivedDataSupport.releaseLifecycleLock(
                first,
                fileManager: fileManager
            )
        }
        #expect(!(XcodeBuildMCPDerivedDataSupport.isLifecycleLockHeld(
                forManagedDerivedDataPath: derivedData.path,
                homeDirectory: temporaryHome,
                fileManager: fileManager,
                isProcessAlive: { _ in false }
            )))
    }

    @Test func symlinkedHomeAllowlistsOrdinaryCachesConsistently() async throws {
        let fileManager = FileManager.default
        let container = fileManager.temporaryDirectory
            .appendingPathComponent("PureMac-XcodeBuildMCP-CacheHome-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: container) }

        let realHome = container.appendingPathComponent("real-home", isDirectory: true)
        let linkedHome = container.appendingPathComponent("linked-home", isDirectory: true)
        let cacheDir = realHome.appendingPathComponent("Library/Caches/com.example.junk", isDirectory: true)
        try fileManager.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: container, withIntermediateDirectories: true)
        try fileManager.createSymbolicLink(at: linkedHome, withDestinationURL: realHome)
        try Data(repeating: 0x11, count: 4_096)
            .write(to: cacheDir.appendingPathComponent("blob"))

        let item = CleanableItem(
            name: "com.example.junk",
            path: cacheDir.path,
            size: 4_096,
            category: .userCache,
            isSelected: true,
            lastModified: nil
        )
        let result = await CleaningEngine(homeDirectory: linkedHome).cleanItems([item]) { _ in }

        #expect((result.itemsCleaned) == (1))
        #expect(result.errors.isEmpty)
        #expect(!(fileManager.fileExists(atPath: cacheDir.appendingPathComponent("blob").path)))
    }

    @Test func symlinkedHomeStillRefusesCloudProviderState() async throws {
        let fileManager = FileManager.default
        let container = fileManager.temporaryDirectory
            .appendingPathComponent("PureMac-XcodeBuildMCP-ProviderHome-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: container) }

        let realHome = container.appendingPathComponent("real-home", isDirectory: true)
        let linkedHome = container.appendingPathComponent("linked-home", isDirectory: true)
        let birdCache = realHome.appendingPathComponent("Library/Caches/com.apple.bird", isDirectory: true)
        let cloudStorage = realHome.appendingPathComponent("Library/CloudStorage/Dropbox", isDirectory: true)
        let ordinaryCache = realHome.appendingPathComponent("Library/Caches/com.example.junk", isDirectory: true)
        for directory in [birdCache, cloudStorage, ordinaryCache] {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
            try Data(repeating: 0x22, count: 4_096).write(to: directory.appendingPathComponent("blob"))
        }
        try fileManager.createSymbolicLink(at: linkedHome, withDestinationURL: realHome)

        let scan = await ScanEngine(homeDirectory: linkedHome).scanCategory(.userCache)
        #expect(scan.items.contains { $0.path.hasSuffix("/Library/Caches/com.example.junk") })
        #expect(!(scan.items.contains { $0.path.hasSuffix("/Library/Caches/com.apple.bird") }))

        let items = [birdCache, cloudStorage].map { directory in
            CleanableItem(
                name: directory.lastPathComponent,
                path: directory.path,
                size: 4_096,
                category: .userCache,
                isSelected: true,
                lastModified: nil
            )
        }
        let result = await CleaningEngine(homeDirectory: linkedHome).cleanItems(items) { _ in }

        #expect((result.itemsCleaned) == (0))
        #expect(result.cleanedPaths.isEmpty)
        #expect((result.skippedPaths.count) == (2))
        for directory in [birdCache, cloudStorage] {
            #expect(fileManager.fileExists(atPath: directory.appendingPathComponent("blob").path))
        }
        #expect(ProviderPaths.isProviderOwned(birdCache.path, homeDirectory: linkedHome))
        #expect(ProviderPaths.isProviderOwned(
            linkedHome.appendingPathComponent("Library/CloudStorage/Dropbox").path,
            homeDirectory: linkedHome
        ))
    }

    @Test func scheduledAutoCleanAllowsOldUnlockedManagedDerivedData() {
        let item = CleanableItem(
            name: "XcodeBuildMCP: PureMac",
            path: "/Users/tester/Library/Developer/XcodeBuildMCP/workspaces/PureMac-59316969cafe/DerivedData",
            size: 4_096,
            category: .xcodeJunk,
            isSelected: true,
            lastModified: Date(timeIntervalSince1970: 0)
        )

        #expect(XcodeBuildMCPDerivedDataSupport.isEligibleForScheduledAutoClean(
                item,
                homeDirectory: URL(fileURLWithPath: "/Users/tester", isDirectory: true),
                now: Date(timeIntervalSince1970: XcodeBuildMCPDerivedDataSupport.scheduledCleanupAge + 1)
            ))
    }

    @Test func scheduledAutoCleanRejectsRecentManagedDerivedData() {
        let now = Date(timeIntervalSince1970: 10_000_000)
        let item = CleanableItem(
            name: "XcodeBuildMCP: PureMac",
            path: "/Users/tester/Library/Developer/XcodeBuildMCP/workspaces/PureMac-59316969cafe/DerivedData",
            size: 4_096,
            category: .xcodeJunk,
            isSelected: true,
            lastModified: now.addingTimeInterval(-XcodeBuildMCPDerivedDataSupport.scheduledCleanupAge + 1)
        )

        #expect(!(XcodeBuildMCPDerivedDataSupport.isEligibleForScheduledAutoClean(
                item,
                homeDirectory: URL(fileURLWithPath: "/Users/tester", isDirectory: true),
                now: now
            )))
    }

    @Test func scheduledAutoCleanRejectsManagedDerivedDataWithActiveLifecycleLock() throws {
        let fileManager = FileManager.default
        let temporaryHome = fileManager.temporaryDirectory
            .appendingPathComponent("PureMac-XcodeBuildMCP-ScheduledLock-\(UUID().uuidString)", isDirectory: true)
        defer { try? fileManager.removeItem(at: temporaryHome) }

        let derivedData = temporaryHome.appendingPathComponent(
            "Library/Developer/XcodeBuildMCP/workspaces/PureMac-59316969cafe/DerivedData",
            isDirectory: true
        )
        let lockDir = temporaryHome.appendingPathComponent(
            "Library/Developer/XcodeBuildMCP/workspaces/PureMac-59316969cafe/locks/filesystem-lifecycle.lock",
            isDirectory: true
        )
        try fileManager.createDirectory(at: derivedData, withIntermediateDirectories: true)
        try fileManager.createDirectory(at: lockDir, withIntermediateDirectories: true)

        let now = Date(timeIntervalSince1970: 10_000_000)
        let owner: [String: Any] = [
            "token": UUID().uuidString,
            "pid": 4242,
            "purpose": "filesystem-lifecycle",
            "acquiredAtMs": (now.timeIntervalSince1970 - 60) * 1000,
            "expiresAtMs": (now.timeIntervalSince1970 + 60) * 1000,
        ]
        try JSONSerialization.data(withJSONObject: owner)
            .write(to: lockDir.appendingPathComponent("owner.json"))

        let item = CleanableItem(
            name: "XcodeBuildMCP: PureMac",
            path: derivedData.path,
            size: 4_096,
            category: .xcodeJunk,
            isSelected: true,
            lastModified: now.addingTimeInterval(-XcodeBuildMCPDerivedDataSupport.scheduledCleanupAge - 1)
        )

        #expect(!(XcodeBuildMCPDerivedDataSupport.isEligibleForScheduledAutoClean(
                item,
                homeDirectory: temporaryHome,
                now: now,
                fileManager: fileManager,
                isProcessAlive: { _ in false }
            )))
    }

    @Test func scheduledAutoCleanKeepsOrdinarySelectionSemantics() {
        let ordinary = CleanableItem(
            name: "DerivedData",
            path: "/Users/tester/Library/Developer/Xcode/DerivedData",
            size: 4_096,
            category: .xcodeJunk,
            isSelected: true,
            lastModified: nil
        )
        let home = URL(fileURLWithPath: "/Users/tester", isDirectory: true)

        #expect(XcodeBuildMCPDerivedDataSupport.isEligibleForScheduledAutoClean(ordinary, homeDirectory: home))
    }
}
