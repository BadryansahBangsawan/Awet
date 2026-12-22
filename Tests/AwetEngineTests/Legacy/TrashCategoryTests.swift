import Testing
import Foundation
@testable import AwetEngine

@Suite(.serialized) final class TrashCategoryTests {
    private let fileManager = FileManager.default
    private var fixtureHome: URL!

    init() throws {
        fixtureHome = fileManager.temporaryDirectory
            .appendingPathComponent("TrashCategoryTests-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: fixtureHome, withIntermediateDirectories: true)
    }

    deinit {
        if let fixtureHome { try? fileManager.removeItem(at: fixtureHome) }
    }

    @Test func trashIsMeasuredBySmartScanButNeverScheduledOrBulkCleaned() {
        #expect(CleaningCategory.smartScanCategories.contains(.trash))
        #expect(!(CleaningCategory.scannable.contains(.trash)))
        #expect(!(ScheduleConfig().categoriesToScan.contains(.trash)))
        #expect((CleaningCategory.smartScanCategories.filter { $0 != .trash }) == (CleaningCategory.scannable))
    }

    @Test func trashMetadataMatchesOtherCategories() {
        #expect((CleaningCategory.trash.rawValue) == ("Trash"))
        #expect((CleaningCategory.trash.icon) == ("trash.fill"))
        #expect(!(CleaningCategory.trash.description.isEmpty))
    }

    @Test func scanMeasuresTopLevelTrashEntriesWithoutSelectingThem() async throws {
        let trash = fixtureHome.appendingPathComponent(".Trash", isDirectory: true)
        let folder = trash.appendingPathComponent("Old Project", isDirectory: true)
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(repeating: 1, count: 8_192).write(to: folder.appendingPathComponent("a.bin"))
        try Data(repeating: 2, count: 4_096).write(to: folder.appendingPathComponent("b.bin"))
        try Data(repeating: 3, count: 100).write(to: trash.appendingPathComponent("tiny.txt"))
        try Data(repeating: 4, count: 10).write(to: trash.appendingPathComponent(".DS_Store"))

        let result = await ScanEngine(homeDirectory: fixtureHome).scanCategory(.trash)

        #expect((result.category) == (.trash))
        #expect((Set(result.items.map(\.name))) == (["Old Project", "tiny.txt"]))
        #expect(result.items.allSatisfy { !$0.isSelected })
        #expect(result.items.allSatisfy { $0.category == .trash })
        #expect((result.totalSize) >= (8_192 + 4_096 + 100))
        #expect((result.totalSize) == (result.items.reduce(0) { $0 + $1.size }))
    }

    @Test func unreadableOrMissingTrashScansAsEmpty() async {
        let result = await ScanEngine(homeDirectory: fixtureHome).scanCategory(.trash)

        #expect((result.category) == (.trash))
        #expect(result.items.isEmpty)
        #expect((result.totalSize) == (0))
    }
}
