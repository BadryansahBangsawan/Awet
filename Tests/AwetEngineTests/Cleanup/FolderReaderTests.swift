import Darwin
import Foundation
import Testing
@testable import AwetEngine

struct FolderReaderTests {
    @Test func itReportsWhatTheSystemSaysAboutEveryEntry() throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        let root = sandbox.root.appendingPathComponent("tree")
        for index in 0..<1500 { try makeFixtureFile(root.appendingPathComponent("many/file-\(index)-é"), size: index % 7 * 3000) }
        let file = try makeFixtureFile(root.appendingPathComponent(".hidden/deep/a.bin"), size: 10_000)
        try setModifiedDaysAgo(file, 3)
        try FileManager.default.linkItem(at: file, to: root.appendingPathComponent("second"))
        try FileManager.default.createSymbolicLink(at: root.appendingPathComponent("link"), withDestinationURL: root)

        var seen: [String: FolderReader.Entry] = [:]
        var levels: [String: Int] = [:]
        for found in FolderReader.read([root.path], collecting: [(FolderReader.Place, FolderReader.Entry)](), { $0.append(($1, $2)); return true }).joined() {
            #expect(seen.updateValue(found.1, forKey: found.0.folder + "/" + found.1.name) == nil, "met twice")
            levels[found.1.name] = found.0.level
        }

        let expected = try #require(FileManager.default.enumerator(atPath: root.path)).compactMap { $0 as? String }
        #expect(Set(seen.keys) == Set(expected.map { root.path + "/" + $0 }))
        for (path, entry) in seen {
            var info = stat()
            #expect(lstat(path, &info) == 0)
            #expect(entry.fileID == info.st_ino)
            #expect((entry.kind == .folder) == (info.st_mode & S_IFMT == S_IFDIR))
            #expect(abs(try #require(entry.modified).timeIntervalSince1970 - Double(info.st_mtimespec.tv_sec)) < 1)
            guard entry.kind == .file else { continue }
            #expect(entry.linkCount == Int(info.st_nlink) && entry.allocated == Int64(info.st_blocks) * 512)
            #expect(entry.privateSize == FileSizeCalculator.privateFileSize(atPath: path))
        }
        #expect(seen[root.path + "/link"]?.kind == .link)
        #expect(levels["many"] == 1 && levels["a.bin"] == 3)
    }

    @Test func aFolderThatIsRefusedOrMissingHasNothingInIt() throws {
        let sandbox = try TestSandbox()
        defer { sandbox.cleanUp() }
        try makeFixtureFile(sandbox.root.appendingPathComponent("a/b/c"))
        let missing = sandbox.root.path + "/missing"
        let names = FolderReader.read([missing, sandbox.root.path], collecting: [String]()) { names, place, entry in
            #expect(place.root == 1)
            names.append(entry.name)
            return entry.name != "b"
        }.flatMap { $0 }
        #expect(names.contains("b") && !names.contains("c"))
        #expect(FileSizeCalculator.directorySizes(of: []).isEmpty)
    }
}
