import Foundation
import Darwin
import Testing
@testable import AwetEngine

@Suite(.serialized) final class DuplicateFinderTests {
    private var temporaryFolders: [URL] = []

    deinit {
        for folder in temporaryFolders {
            try? FileManager.default.removeItem(at: folder)
        }
        temporaryFolders = []
    }

    @Test func scanGroupsOnlyByteIdenticalFiles() async throws {
        let folder = try makeTemporaryFolder()
        try write("same payload", to: folder.appendingPathComponent("A.txt"))
        try write("same payload", to: folder.appendingPathComponent("B.txt"))
        try write("different!!!", to: folder.appendingPathComponent("C.txt"))

        let result = try await DuplicateFinder(cleanupLog: .test).scan(folders: [folder])

        #expect((result.groups.count) == (1))
        #expect((Set(result.groups[0].files.map(\.url.lastPathComponent))) == (["A.txt", "B.txt"]))
        #expect((result.groups[0].reclaimableSize) == (12))
        #expect((result.filesInspected) == (3))
    }

    @Test func scanDoesNotCountHardLinksAsRecoverableCopies() async throws {
        let folder = try makeTemporaryFolder()
        let original = folder.appendingPathComponent("original.bin")
        let hardLink = folder.appendingPathComponent("hard-link.bin")
        let independentCopy = folder.appendingPathComponent("copy.bin")
        try write("identical hard-link payload", to: original)
        try FileManager.default.linkItem(at: original, to: hardLink)
        try write("identical hard-link payload", to: independentCopy)

        let result = try await DuplicateFinder(cleanupLog: .test).scan(folders: [folder])

        #expect((result.groups.count) == (1))
        #expect((result.groups[0].files.count) == (2))
        #expect((result.skippedFiles.filter { $0.reason == .hardLink }.count) == (1))
        #expect((result.groups[0].reclaimableSize) == (27))
    }

    @Test func scanSkipsSymbolicLinksPackagesAndCloudPlaceholders() async throws {
        let folder = try makeTemporaryFolder()
        let source = folder.appendingPathComponent("source.data")
        let copy = folder.appendingPathComponent("copy.data")
        let symlink = folder.appendingPathComponent("linked.data")
        let package = folder.appendingPathComponent("Archive.app", isDirectory: true)
        try write("duplicate", to: source)
        try write("duplicate", to: copy)
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: source)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        try write("duplicate", to: package.appendingPathComponent("hidden.data"))
        try write("duplicate", to: folder.appendingPathComponent("pending.icloud"))

        let result = try await DuplicateFinder(cleanupLog: .test).scan(folders: [folder])

        #expect((result.groups.count) == (1))
        #expect((Set(result.groups[0].files.map(\.url.lastPathComponent))) == (["source.data", "copy.data"]))
        #expect(result.skippedFiles.contains { $0.url == symlink && $0.reason == .symbolicLink })
        #expect(result.skippedFiles.contains { $0.url == package && $0.reason == .package })
        #expect(result.skippedFiles.contains { $0.url.lastPathComponent == "pending.icloud" && $0.reason == .cloudPlaceholder })
        #expect(!(result.groups.flatMap(\.files).contains { $0.url.path.contains("Archive.app/") }))
    }

    /// Copies inside a project or a repository belong to it: without them it breaks.
    @Test func scanLeavesHiddenFilesAndProjectsAlone() async throws {
        let folder = try makeTemporaryFolder()
        let markers = [
            "repo/.git/HEAD", "node/package.json", "rust/Cargo.toml", "ios/App.xcodeproj/project.pbxproj", "deep/er/py/pyproject.toml",
        ]
        for marker in markers {
            try write("marker of \(marker)", to: folder.appendingPathComponent(marker))
            let project = folder.appendingPathComponent(marker.components(separatedBy: "/").prefix(marker.hasPrefix("deep") ? 3 : 1).joined(separator: "/"))
            try write("shared source", to: project.appendingPathComponent("src/a.txt"))
        }
        try write("shared source", to: folder.appendingPathComponent(".hidden/a.txt"))
        try write("shared source", to: folder.appendingPathComponent(".secret"))
        try write("shared source", to: folder.appendingPathComponent("deep/er/a.txt"))
        let finder = DuplicateFinder(cleanupLog: .test)

        #expect(try await finder.scan(folders: [folder]).groups.isEmpty)
        try write("shared source", to: folder.appendingPathComponent("plain/a.txt"))
        let found = try await finder.scan(folders: [folder]).groups.flatMap(\.files).map(\.url.path)
        #expect(Set(found.map { String($0.dropFirst(folder.path.count + 1)) }) == ["deep/er/a.txt", "plain/a.txt"])

        for project in ["repo", "node", "ios"] {
            try write("shared source", to: folder.appendingPathComponent("\(project)/b.txt"))
            #expect(try await finder.scan(folders: [folder.appendingPathComponent(project)]).groups.isEmpty, "\(project) as the chosen folder")
        }
    }

    @Test func datalessFileFlagIsRecognizedWithoutReadingFileContents() {
        #expect(DuplicateFinder.isDatalessFile(flags: UInt32(SF_DATALESS)))
        #expect(DuplicateFinder.isDatalessFile(flags: UInt32(SF_DATALESS) | UInt32(UF_HIDDEN)))
        #expect(!(DuplicateFinder.isDatalessFile(flags: UInt32(UF_HIDDEN))))
    }

    @Test func mutationAfterScanStopsTrashAction() async throws {
        let folder = try makeTemporaryFolder()
        let first = folder.appendingPathComponent("first.txt")
        let second = folder.appendingPathComponent("second.txt")
        try write("same bytes", to: first)
        try write("same bytes", to: second)
        let result = try await DuplicateFinder(cleanupLog: .test).scan(folders: [folder])
        let group = try #require(result.groups.first)
        let selected = try #require(group.files.first { $0.url != group.keeper.url })
        try write("new content", to: selected.url)
        let finder = DuplicateFinder(cleanupLog: .test, trashHandler: { _ in
            Issue.record("Trash must not be called after a file changes")
        })

        do {
            _ = try await finder.moveToTrash(group: group, selectedIDs: [selected.url])
            Issue.record("Expected changed-file validation to fail")
        } catch let error as DuplicateFinderError {
            guard case .fileChanged = error else {
                Issue.record("Unexpected error: \(error)")
                return
            }
        }
        #expect(FileManager.default.fileExists(atPath: selected.url.path))
        #expect(FileManager.default.fileExists(atPath: group.keeper.url.path))
    }

    @Test func changedKeeperStopsTrashAction() async throws {
        let folder = try makeTemporaryFolder()
        try write("keeper bytes", to: folder.appendingPathComponent("first.txt"))
        try write("keeper bytes", to: folder.appendingPathComponent("second.txt"))
        let result = try await DuplicateFinder(cleanupLog: .test).scan(folders: [folder])
        let group = try #require(result.groups.first)
        let selected = try #require(group.files.first { $0.url != group.keeper.url })
        try write("keeper moved", to: group.keeper.url)
        let finder = DuplicateFinder(cleanupLog: .test, trashHandler: { _ in
            Issue.record("Trash must not be called when the keeper changes")
        })

        do {
            _ = try await finder.moveToTrash(group: group, selectedIDs: [selected.url])
            Issue.record("Expected keeper validation to fail")
        } catch let error as DuplicateFinderError {
            guard case .keeperChanged = error else {
                Issue.record("Unexpected error: \(error)")
                return
            }
        }
        #expect(FileManager.default.fileExists(atPath: selected.url.path))
        #expect(FileManager.default.fileExists(atPath: group.keeper.url.path))
    }

    @Test func keeperCannotBeSelectedForTrash() async throws {
        let folder = try makeTemporaryFolder()
        try write("protected", to: folder.appendingPathComponent("first.txt"))
        try write("protected", to: folder.appendingPathComponent("second.txt"))
        let result = try await DuplicateFinder(cleanupLog: .test).scan(folders: [folder])
        let group = try #require(result.groups.first)
        let finder = DuplicateFinder(cleanupLog: .test, trashHandler: { _ in
            Issue.record("Trash must not be called for the protected copy")
        })

        do {
            _ = try await finder.moveToTrash(group: group, selectedIDs: [group.keeper.url])
            Issue.record("Expected protected-copy validation to fail")
        } catch let error as DuplicateFinderError {
            guard case .invalidSelection(let path) = error else {
                Issue.record("Unexpected error: \(error)")
                return
            }
            #expect((path) == (group.keeper.url.path))
        }
        #expect(FileManager.default.fileExists(atPath: group.keeper.url.path))
    }

    @Test func pathReplacementImmediatelyBeforeTrashIsRejected() async throws {
        let folder = try makeTemporaryFolder()
        try write("race-safe", to: folder.appendingPathComponent("first.txt"))
        try write("race-safe", to: folder.appendingPathComponent("second.txt"))
        let result = try await DuplicateFinder(cleanupLog: .test).scan(folders: [folder])
        let group = try #require(result.groups.first)
        let selected = try #require(group.files.first { $0.url != group.keeper.url })
        let finder = DuplicateFinder(
            cleanupLog: .test,
            trashHandler: { _ in Issue.record("A replaced path must never reach Trash") },
            preTrashHandler: { url in try Data("intruder".utf8).write(to: url, options: .atomic) }
        )

        let report = try await finder.moveToTrash(group: group, selectedIDs: [selected.url])

        #expect(report.trashedFiles.isEmpty)
        #expect((report.failures.map(\.url)) == ([selected.url]))
        #expect(FileManager.default.fileExists(atPath: selected.url.path))
        #expect(FileManager.default.fileExists(atPath: group.keeper.url.path))
    }

    @Test func validActionUsesTrashHandlerAndKeepsOriginal() async throws {
        let folder = try makeTemporaryFolder()
        try write("safe copy", to: folder.appendingPathComponent("first.txt"))
        try write("safe copy", to: folder.appendingPathComponent("second.txt"))
        let result = try await DuplicateFinder(cleanupLog: .test).scan(folders: [folder])
        let group = try #require(result.groups.first)
        let selected = try #require(group.files.first { $0.url != group.keeper.url })
        let recorder = URLRecorder()
        let finder = DuplicateFinder(cleanupLog: .test, trashHandler: { recorder.append($0) })

        let report = try await finder.moveToTrash(group: group, selectedIDs: [selected.url])

        #expect((report.trashedFiles.map(\.url)) == ([selected.url]))
        #expect(report.failures.isEmpty)
        #expect((recorder.urls) == ([selected.url]))
        #expect(FileManager.default.fileExists(atPath: group.keeper.url.path))
    }

    @Test func scanDropsExcludedDuplicates() async throws {
        let folder = try makeTemporaryFolder()
        try write("excluded scan payload", to: folder.appendingPathComponent("first.txt"))
        try write("excluded scan payload", to: folder.appendingPathComponent("second.txt"))
        let selected = folder.appendingPathComponent("second.txt")

        let saved = UserDefaults.standard.stringArray(forKey: CleanupExclusions.defaultsKey)
        defer {
            if let saved {
                UserDefaults.standard.set(saved, forKey: CleanupExclusions.defaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: CleanupExclusions.defaultsKey)
            }
        }
        CleanupExclusions.add(selected.path)

        let result = try await DuplicateFinder(cleanupLog: .test).scan(folders: [folder])

        #expect(result.groups.isEmpty, "with one of two copies excluded there is nothing left to offer")
    }

    @Test func moveToTrashHonoursCleanupExclusions() async throws {
        let folder = try makeTemporaryFolder()
        try write("excluded duplicate payload", to: folder.appendingPathComponent("first.txt"))
        try write("excluded duplicate payload", to: folder.appendingPathComponent("second.txt"))
        let result = try await DuplicateFinder(cleanupLog: .test).scan(folders: [folder])
        let group = try #require(result.groups.first)
        let selected = try #require(group.files.first { $0.url != group.keeper.url })

        let saved = UserDefaults.standard.stringArray(forKey: CleanupExclusions.defaultsKey)
        defer {
            if let saved {
                UserDefaults.standard.set(saved, forKey: CleanupExclusions.defaultsKey)
            } else {
                UserDefaults.standard.removeObject(forKey: CleanupExclusions.defaultsKey)
            }
        }
        // The user excluded the file after the duplicate scan.
        CleanupExclusions.add(selected.url.path)

        let recorder = URLRecorder()
        let finder = DuplicateFinder(cleanupLog: .test, trashHandler: { recorder.append($0) })
        let report = try await finder.moveToTrash(group: group, selectedIDs: [selected.url])

        #expect(recorder.urls.isEmpty, "a path excluded from cleanup must not be moved to the Trash by Duplicate Finder")
        #expect(report.trashedFiles.isEmpty)
        #expect((report.skippedFiles) == ([selected.url]))
        #expect(FileManager.default.fileExists(atPath: selected.url.path))
    }

    private func makeTemporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("Awet-DuplicateFinderTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        temporaryFolders.append(folder)
        return folder
    }

    private func write(_ string: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try #require(string.data(using: .utf8)).write(to: url, options: .atomic)
    }
}

private final class URLRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [URL] = []

    var urls: [URL] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func append(_ url: URL) {
        lock.lock()
        storage.append(url)
        lock.unlock()
    }
}
