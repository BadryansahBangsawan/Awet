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

}
