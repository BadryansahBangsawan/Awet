import Testing
import Foundation
@testable import AwetEngine

@Suite(.serialized) final class LegacyMigrationTests {
    private let old = MemoryDefaults()
    private let new = MemoryDefaults()
    private var root: URL!

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("legacy-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    private func migrate() throws {
        LegacyMigration.run(
            oldDefaults: old,
            newDefaults: new,
            oldSupport: root.appendingPathComponent("PureMac"),
            newSupport: root.appendingPathComponent("Sift")
        )
    }

    @Test func copiesOldSettingsWithoutOverwritingNewOnes() throws {
        old.set("dark", forKey: "PureMac.Appearance")
        old.set(true, forKey: "PureMac.OnboardingComplete")
        old.set(250, forKey: "settings.cleaning.largeFileThresholdMB")
        new.set("light", forKey: "PureMac.Appearance")

        try migrate()

        #expect((new.string(forKey: "PureMac.Appearance")) == ("light"))
        #expect(new.bool(forKey: "PureMac.OnboardingComplete"))
        #expect((new.integer(forKey: "settings.cleaning.largeFileThresholdMB")) == (250))
        #expect((old.string(forKey: "PureMac.Appearance")) == ("dark"), "old settings stay in place")
    }

    @Test func runsOnlyOnce() throws {
        old.set("blue", forKey: "PureMac.Accent")
        try migrate()
        new.removeObject(forKey: "PureMac.Accent")

        try migrate()

        #expect((new.string(forKey: "PureMac.Accent")) == nil, "a second launch must not re-import")
    }

    @Test func copiesApplicationSupportWhenTheNewFolderIsMissing() throws {
        let oldFolder = root.appendingPathComponent("PureMac")
        try FileManager.default.createDirectory(at: oldFolder, withIntermediateDirectories: true)
        try Data("history".utf8).write(to: oldFolder.appendingPathComponent("cleanup-history.json"))

        try migrate()

        let copied = root.appendingPathComponent("Sift/cleanup-history.json")
        #expect((try String(contentsOf: copied, encoding: .utf8)) == ("history"))
        #expect(FileManager.default.fileExists(atPath: oldFolder.appendingPathComponent("cleanup-history.json").path))
    }

    @Test func leavesAnExistingNewFolderAlone() throws {
        let oldFolder = root.appendingPathComponent("PureMac")
        let newFolder = root.appendingPathComponent("Sift")
        try FileManager.default.createDirectory(at: oldFolder, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: newFolder, withIntermediateDirectories: true)
        try Data("old".utf8).write(to: oldFolder.appendingPathComponent("a.json"))
        try Data("new".utf8).write(to: newFolder.appendingPathComponent("a.json"))

        try migrate()

        #expect((try String(contentsOf: newFolder.appendingPathComponent("a.json"), encoding: .utf8)) == ("new"))
    }

    @Test func nothingToMigrateIsHarmless() throws {
        try migrate()
        #expect(!(FileManager.default.fileExists(atPath: root.appendingPathComponent("Sift").path)))
    }

    @Test func doesNotMarkDoneWhenTheCopyFails() throws {
        let oldFolder = root.appendingPathComponent("PureMac")
        try FileManager.default.createDirectory(at: oldFolder, withIntermediateDirectories: true)
        try Data("history".utf8).write(to: oldFolder.appendingPathComponent("cleanup-history.json"))

        // A regular file where the destination's parent should be makes the
        // copy fail without touching any real Application Support folder.
        let blocker = root.appendingPathComponent("blocker")
        try Data("not a directory".utf8).write(to: blocker)
        let badNewSupport = blocker.appendingPathComponent("Sift")

        old.set("dark", forKey: "PureMac.Appearance")

        LegacyMigration.run(
            oldDefaults: old,
            newDefaults: new,
            oldSupport: oldFolder,
            newSupport: badNewSupport
        )

        #expect(!(new.bool(forKey: LegacyMigration.doneKey)), "A failed copy must be retried on the next launch")
    }


    @Test func retriesOnTheNextLaunchAfterTheDestinationIsFixed() throws {
        let oldFolder = root.appendingPathComponent("PureMac")
        try FileManager.default.createDirectory(at: oldFolder, withIntermediateDirectories: true)
        try Data("history".utf8).write(to: oldFolder.appendingPathComponent("cleanup-history.json"))
        let blocker = root.appendingPathComponent("blocker")
        try Data("not a directory".utf8).write(to: blocker)

        LegacyMigration.run(
            oldDefaults: old,
            newDefaults: new,
            oldSupport: oldFolder,
            newSupport: blocker.appendingPathComponent("Sift")
        )
        #expect(!(new.bool(forKey: LegacyMigration.doneKey)))

        try FileManager.default.removeItem(at: blocker)
        LegacyMigration.run(
            oldDefaults: old,
            newDefaults: new,
            oldSupport: oldFolder,
            newSupport: root.appendingPathComponent("Sift")
        )

        #expect(new.bool(forKey: LegacyMigration.doneKey))
        #expect((try String(contentsOf: root.appendingPathComponent("Sift/cleanup-history.json"), encoding: .utf8)) == ("history"))
    }

    @Test func nothingToCopyStillMarksDone() throws {

        try migrate()

        #expect(new.bool(forKey: LegacyMigration.doneKey))
    }

}
