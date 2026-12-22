import Foundation
import Testing
@testable import AwetEngine

@Suite(.serialized) final class AppleIntelligenceTests {
    private var temporaryFolders: [URL] = []

    deinit {
        for folder in temporaryFolders { try? FileManager.default.removeItem(at: folder) }
    }

    private final class FakeAssets: AppleAssetServicing {
        var available = true
        var assetTypes: [String: String] = Dictionary(
            uniqueKeysWithValues: AppleIntelligenceCatalog.modelSets.map { ($0.name, $0.assetType) })
        /// Bytes by asset type; nil means the service does not answer.
        var bytesByType: [String: Int64]? = [:]
        var resetCalls: [[String]] = []
        var resetResult: AppleAssetResetOutcome = .done

        var isAvailable: Bool { available }

        func assetType(for set: String) -> String? { assetTypes[set] }

        func inventory() -> [String: Int64]? { bytesByType }

        func downloadedBytes(for set: String) -> Int64? {
            guard let bytesByType else { return nil }
            guard let type = assetTypes[set] else { return nil }
            return bytesByType[type] ?? 0
        }

        func reset(sets: [String]) -> AppleAssetResetOutcome {
            resetCalls.append(sets)
            return resetResult
        }
    }

    private final class FakePreferences: ApplePreferenceStoring {
        var values: [String: ApplePreferenceValue] = [:]
        var forced: Set<String> = []

        private func key(_ domain: String, _ key: String) -> String { "\(domain):\(key)" }

        func read(domain: String, key: String) -> ApplePreferenceValue? {
            values[self.key(domain, key)]
        }

        func userValue(domain: String, key: String) -> ApplePreferenceValue? {
            values[self.key(domain, key)]
        }

        func isForced(domain: String, key: String) -> Bool {
            forced.contains(self.key(domain, key))
        }

        func write(_ value: ApplePreferenceValue?, domain: String, key: String) {
            if let value {
                values[self.key(domain, key)] = value
            } else {
                values[self.key(domain, key)] = nil
            }
        }
    }

    private final class FakeProfiles: AppleProfileWriting {
        var written: Data?
        var opened: URL?
        var failure: Error?

        func write(_ data: Data) throws -> URL {
            if let failure { throw failure }
            written = data
            return URL(fileURLWithPath: "/tmp/Sift-AppleIntelligence.mobileconfig")
        }

        func open(_ url: URL) { opened = url }
    }

    private func version(_ major: Int, _ minor: Int) -> OperatingSystemVersion {
        OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 0)
    }

    private func makeService(
        version: (Int, Int) = (26, 0),
        assets: FakeAssets = FakeAssets(),
        preferences: FakePreferences = FakePreferences(),
        profiles: FakeProfiles = FakeProfiles(),
        directory: URL? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> (AppleIntelligenceService, FakeAssets, FakePreferences, FakeProfiles, URL) {
        let folder = directory ?? FileManager.default.temporaryDirectory
            .appendingPathComponent("sift-apple-ai-\(UUID().uuidString)")
        temporaryFolders.append(folder)
        let service = AppleIntelligenceService(
            assets: assets,
            preferences: preferences,
            profiles: profiles,
            journal: AppleTweakJournal(directory: folder),
            platform: ApplePlatform(
                version: self.version(version.0, version.1), isAppleSilicon: true),
            retryDelays: [],
            sleep: { _ in })
        return (service, assets, preferences, profiles, folder)
    }

    // MARK: plan

    @Test func planTurnsOffEveryAvailableFeatureAndRemovesEveryModelSet() throws {
        let (service, _, _, _, _) = makeService()
        let plan = service.plan(AppleIntelligenceSelection())

        let available = AppleIntelligenceCatalog.availableFeatures(on: version(26, 0))
        #expect((plan.featuresTurnedOff.map(\.id)) == (available.map(\.id)))
        #expect((plan.modelSets.map(\.name)) == (AppleIntelligenceCatalog.setsToRemove(keeping: [], on: version(26, 0))))
        #expect((plan.profile?.keep) == ([]))
        #expect(!(plan.isEmpty))
    }

    @Test func planKeepsAChosenFeatureAndOnlyTheModelsItNeeds() throws {
        let (service, _, _, _, _) = makeService()
        let plan = service.plan(AppleIntelligenceSelection(keep: ["writing-tools"]))

        #expect(!(plan.featuresTurnedOff.contains { $0.id == "writing-tools" }))
        #expect(!(plan.modelSets.contains { $0.name == AppleIntelligenceCatalog.foundationModels }))
        #expect(plan.modelSets.contains { $0.name == AppleIntelligenceCatalog.visualModels })
        #expect((plan.profile?.keep) == (["writing-tools"]))
    }

    @Test func unsupportedMacOSPlansNothing() throws {
        let (service, _, _, _, _) = makeService(version: (15, 0))
        let status = service.status()
        let plan = service.plan(AppleIntelligenceSelection())

        #expect(!(status.supported))
        #expect((status.overall) == (.unavailable))
        #expect(plan.isEmpty)
    }

    @Test func missingAssetServiceFallsBackToGuidance() throws {
        let assets = FakeAssets()
        assets.available = false
        let (service, _, _, _, _) = makeService(assets: assets)
        let status = service.status()
        let plan = service.plan(AppleIntelligenceSelection())

        #expect(!(status.supported))
        #expect(!(status.assetsAvailable))
        #expect(plan.isEmpty)
    }

    // MARK: profile

    @Test func profileRestrictsTurnedOffFeaturesAndBlocksExactlyTheRemovedSets() throws {
        let (service, _, _, _, _) = makeService()
        let plan = service.plan(AppleIntelligenceSelection(keep: ["writing-tools"]))
        let contents = try #require(plan.profile)
        let data = try AppleIntelligenceProfile.data(contents, on: version(26, 0))
        let plist = try #require(
            try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        let payloads = try #require(plist["PayloadContent"] as? [[String: Any]])
        let restrictions = try #require(
            payloads.first { $0["PayloadType"] as? String == "com.apple.applicationaccess" })

        #expect((restrictions["allowAssistant"] as? Bool) == (false))
        #expect((restrictions["allowGenmoji"] as? Bool) == (false))
        #expect((restrictions["allowWritingTools"]) == nil, "a kept feature is left alone")

        let blocked = payloads.first {
            ($0["PayloadIdentifier"] as? String)?.hasSuffix(".com.apple.MobileAsset") == true
        }
        let blockContent = try #require(blocked?["PayloadContent"] as? [String: Any])
        let forced = try #require(blockContent["com.apple.MobileAsset"] as? [String: Any])
        let entries = try #require(forced["Forced"] as? [[String: Any]])
        let settings = try #require(entries.first?["mcx_preference_settings"] as? [String: String])

        #expect((settings.count) == (plan.modelSets.count))
        #expect(settings.values.allSatisfy { $0.hasPrefix("https://127.0.0.1:9/") })
        #expect(settings.keys.contains { $0.contains(AppleIntelligenceCatalog.visualModels) })
        #expect(!(settings.keys.contains { $0.contains(AppleIntelligenceCatalog.foundationModels) }))
    }

    @Test func profileIsMarkedStaleWhenThisMacOSHasMoreFeatures() throws {
        let all = Set(AppleIntelligenceCatalog.availableFeatures(on: version(26, 0)).map(\.id))
        let old = AppleIntelligenceProfile.Installed(
            on: true, ai: true, kept: [], tweaks: [], features: all.subtracting(["spatial-photos"]))

        #expect(old.isStale(on: version(26, 0)))
        #expect(!(AppleIntelligenceProfile.Installed(on: true, ai: true, features: all)
                .isStale(on: version(26, 0))))
    }

    // MARK: journal and undo

    @Test func applyJournalsPreviousValueAndUndoRestoresIt() throws {
        let (service, _, preferences, _, _) = makeService()
        preferences.values["com.apple.WindowManager:EnableStandardClickToShowDesktop"] = .bool(true)
        let selection = AppleIntelligenceSelection(
            keep: Set(AppleIntelligenceCatalog.availableFeatures(on: version(26, 0)).map(\.id)),
            tweaks: ["click-to-desktop"])

        let result = service.apply(service.plan(selection))
        #expect(result.problems.isEmpty, "\((result.problems.joined(separator: ", ")))")
        #expect((preferences.read(domain: "com.apple.WindowManager", key: "EnableStandardClickToShowDesktop")) == (.bool(false)))

        let entries = try service.journal.load()
        #expect((entries["preference:com.apple.WindowManager:EnableStandardClickToShowDesktop"]?.previous) == (.bool(true)))

        let undone = service.undo(.everything)
        #expect(undone.restored.contains("click-to-desktop"))
        #expect((preferences.read(domain: "com.apple.WindowManager", key: "EnableStandardClickToShowDesktop")) == (.bool(true)))
        #expect(try service.journal.load().isEmpty)
    }

    @Test func undoDeletesAKeyThatWasAbsent() throws {
        let (service, _, preferences, _, _) = makeService()
        let selection = AppleIntelligenceSelection(
            keep: Set(AppleIntelligenceCatalog.availableFeatures(on: version(26, 0)).map(\.id)),
            tweaks: ["desktop-widgets"])

        _ = service.apply(service.plan(selection))
        let entries = try service.journal.load()
        let entry = try #require(
            entries["preference:com.apple.WindowManager:StandardHideWidgets"])
        #expect((entry.previous) == nil)
        #expect((preferences.read(domain: "com.apple.WindowManager", key: "StandardHideWidgets")) == (.bool(true)))

        _ = service.undo(.everything)
        #expect((preferences.read(domain: "com.apple.WindowManager", key: "StandardHideWidgets")) == nil)
    }

    @Test func turningAppleIntelligenceOnOnlyAsksForProfileRemoval() throws {
        let (service, _, _, _, _) = makeService()
        let result = service.undo(.appleIntelligence)

        #expect(result.needsProfileRemoval)
        #expect(result.restored.isEmpty)
        #expect(result.problems.isEmpty)
    }

    @Test func unreadableJournalBlocksChanges() throws {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("sift-apple-ai-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data("garbage".utf8).write(to: folder.appendingPathComponent("apple-tweaks-journal.json"))
        let (service, _, preferences, _, _) = makeService(directory: folder)
        let selection = AppleIntelligenceSelection(
            keep: Set(AppleIntelligenceCatalog.availableFeatures(on: version(26, 0)).map(\.id)),
            tweaks: ["click-to-desktop"])

        let result = service.apply(service.plan(selection))

        #expect(!(result.problems.isEmpty))
        #expect((preferences.read(domain: "com.apple.WindowManager", key: "EnableStandardClickToShowDesktop")) == nil)
    }

    // MARK: model removal

    @Test func anEmptyModelResetIsRefused() throws {
        #expect(throws: (any Error).self) { try AppleAssetReset.validate([]) }

        let (service, assets, _, _, _) = makeService()
        let keepEverything = AppleIntelligenceSelection(
            keep: Set(AppleIntelligenceCatalog.availableFeatures(on: version(26, 0)).map(\.id)))
        let plan = service.plan(keepEverything)
        #expect(plan.modelSets.isEmpty)

        _ = service.apply(plan)
        #expect(assets.resetCalls.isEmpty, "the asset service must never be asked for an empty list")
    }

    @Test func applyRemovesOneSetPerRequestAndReportsFailures() throws {
        let assets = FakeAssets()
        assets.resetResult = .done
        let (service, _, _, profiles, _) = makeService(assets: assets)
        let plan = service.plan(AppleIntelligenceSelection())

        let result = service.apply(plan)

        #expect((assets.resetCalls.count) == (plan.modelSets.count))
        #expect(assets.resetCalls.allSatisfy { $0.count == 1 })
        #expect((result.modelsRemoved.count) == (plan.modelSets.count))
        #expect((profiles.written) != nil)
        #expect((profiles.opened?.lastPathComponent) == ("Sift-AppleIntelligence.mobileconfig"))
    }

    @Test func setWhoseAssetTypeDiffersIsLeftAlone() throws {
        let assets = FakeAssets()
        assets.assetTypes[AppleIntelligenceCatalog.spatialModels] = "com.apple.something.else"
        let (service, _, _, _, _) = makeService(assets: assets)
        let plan = service.plan(AppleIntelligenceSelection())
        #expect(plan.modelSets.contains { $0.name == AppleIntelligenceCatalog.spatialModels })

        let result = service.apply(plan)

        #expect(!(assets.resetCalls.contains([AppleIntelligenceCatalog.spatialModels])))
        #expect(!(result.modelProblems.isEmpty))
    }

    @Test func lockedSetIsRetriedAndThenReported() throws {
        let assets = FakeAssets()
        assets.resetResult = .locked
        let (service, _, _, _, _) = makeService(assets: assets)
        let plan = service.plan(AppleIntelligenceSelection())
        let result = service.apply(plan)

        #expect((assets.resetCalls.count) == (plan.modelSets.count))
        #expect((result.modelProblems.count) == (plan.modelSets.count))
    }
}
