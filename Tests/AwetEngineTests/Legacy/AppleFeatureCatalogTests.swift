import Testing
import Foundation
@testable import AwetEngine

@Suite(.serialized) final class AppleFeatureCatalogTests {
    private func version(_ major: Int, _ minor: Int = 0) -> OperatingSystemVersion {
        OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 0)
    }

    @Test func availabilityUsesMinorVersionForAppleIntelligence() throws {
        let features = AppleFeatureCatalog.features(for: version(15))
        let intelligence = try #require(features.first { $0.id == "intelligence" })
        let images = try #require(features.first { $0.id == "images" })
        #expect(!(intelligence.isAvailable(on: version(15))))
        #expect(intelligence.isAvailable(on: version(15, 1)))
        #expect(!(images.isAvailable(on: version(15, 1))))
        #expect(images.isAvailable(on: version(15, 2)))
        #expect(features.first { $0.id == "siri" }!.isAvailable(on: version(13)))
    }

    @Test func currentMacOSUsesSeparateControlsAndCurrentRestrictionNames() throws {
        let features = AppleFeatureCatalog.features(for: version(27))
        let intelligence = try #require(features.first { $0.id == "intelligence" })
        #expect(intelligence.steps.contains("separate"))
        #expect(!(intelligence.steps.contains("turn off Apple Intelligence")))
        #expect(features.first { $0.id == "extensions" }!.steps.contains("Set Extensions to Blocked"))
        #expect(features.first { $0.id == "images" }!.steps.contains("Enable All Restrictions"))
        #expect(features.first { $0.id == "images" }!.steps.contains("Blocked"))
    }

    @Test func catalogHasUniqueIDsAndOnlyOfficialSupportLinks() {
        for major in [13, 14, 15, 26, 27] {
            let features = AppleFeatureCatalog.features(for: version(major))
            #expect((Set(features.map(\.id)).count) == (features.count))
            #expect(features.allSatisfy { $0.guide.scheme == "https" && $0.guide.host == "support.apple.com" })
            #expect(features.allSatisfy { !$0.steps.isEmpty })
        }
    }
}
