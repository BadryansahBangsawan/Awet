import Foundation
import Testing
import AwetCore
@testable import AwetEngine

@MainActor
@Test func sevenFileFixtureTicksEveryProvenFileAndLeavesSharedGroupUnticked() async throws {
    let fixture = try Fixture()
    let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
    let other = try fixture.makeApp(at: "Applications/Other.app", bundleID: "com.example.other", name: "Other")
    fixture.configureCodesign(
        teamByPath: [app.url.path: "TEAM123", other.url.path: "TEAM456"],
        entitlementsByPath: [
            app.url.path: ["group.com.example.shared"],
            other.url.path: ["group.com.example.shared"],
        ],
        pkgutilFiles: [
            "com.example.fixture": ["Applications/Fixture.app/Contents/Info.plist"]
        ]
    )

    let paths = [
        try fixture.writeFile("home/Library/Preferences/com.example.fixture.plist"),
        try fixture.writeFile("home/Library/Preferences/ByHost/com.example.fixture.0E1D2C3B-1111-2222-3333-444455556666.plist"),
        try fixture.createDirectory("home/Library/Saved Application State/com.example.fixture.savedState"),
        try fixture.createDirectory("home/Library/HTTPStorages/com.example.fixture"),
        try fixture.writePlist("home/Library/LaunchAgents/com.example.fixture.helper.plist", [
            "Label": "com.example.fixture.helper",
            "ProgramArguments": [app.url.appendingPathComponent("Contents/MacOS/Fixture").path],
        ]),
        try fixture.writeFile("private/var/db/receipts/com.example.fixture.bom"),
        try fixture.createDirectory("home/Library/Containers/com.example.fixture"),
    ]
    _ = try fixture.createContainer(
        "home/Library/Group Containers/group.com.example.shared",
        identifier: "group.com.example.shared"
    )

    let service = LiveAppsService(environment: fixture.env)
    let plan = await service.plan(for: app)

    for path in paths {
        let leftover = plan.leftovers.first { leftover in
            leftover.paths.contains { $0.standardizedFileURL.path == path.standardizedFileURL.path }
        }
        let found = try #require(leftover, "expected leftover for \(path.path)")
        guard case .proven(let proof) = found.ownership else {
            Issue.record("expected proven ownership for \(path.path), got \(found.ownership)")
            continue
        }
        #expect(!proof.isEmpty)
        #expect(found.tickedByDefault)
    }

    let sharedGroupPath = fixture.url("home/Library/Group Containers/group.com.example.shared").standardizedFileURL.path
    let shared = try #require(plan.leftovers.first { leftover in
        leftover.paths.contains { $0.standardizedFileURL.path == sharedGroupPath }
    })
    #expect(!shared.tickedByDefault)
    if case .sharedWith(let names) = shared.ownership {
        #expect(names.contains("Other"))
    } else {
        Issue.record("shared group container must be sharedWith, got \(shared.ownership)")
    }
}

@MainActor
@Test func varFoldersCacheAndTempFoldersAreFound() async throws {
    let fixture = try Fixture()
    let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
    let cacheFolder = try fixture.createDirectory("var/folders/xx/C/com.example.fixture")
    let tempFolder = try fixture.createDirectory("var/folders/xx/T/Fixture")

    let service = LiveAppsService(environment: fixture.env)
    let plan = await service.plan(for: app)

    let cacheLeftover = try #require(plan.leftovers.first {
        $0.paths.contains { $0.standardizedFileURL.path == cacheFolder.standardizedFileURL.path }
    })
    #expect(cacheLeftover.kind == .cache)
    #expect(cacheLeftover.layer == .root)
    #expect(cacheLeftover.tickedByDefault)

    let tempLeftover = try #require(plan.leftovers.first {
        $0.paths.contains { $0.standardizedFileURL.path == tempFolder.standardizedFileURL.path }
    })
    #expect(tempLeftover.layer == .root)
    #expect(tempLeftover.tickedByDefault)
}

@MainActor
@Test func clonedFileReportsPrivateSizeNotApparentSize() async throws {
    let fixture = try Fixture()
    let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
    let cacheFolder = try fixture.createDirectory("home/Library/Caches/Fixture")
    let base = cacheFolder.appendingPathComponent("base.bin")
    let clone = cacheFolder.appendingPathComponent("clone.bin")
    let megabyte = Data(repeating: 0x41, count: 1_048_576)
    try megabyte.write(to: base)
    let cloned = clonefile(base.path, clone.path, 0)
    #expect(cloned == 0, "fixture disk must support APFS clones")

    let privateOfClone = try #require(PrivateSize.of(clone))
    #expect(privateOfClone < 1_048_576)

    let service = LiveAppsService(environment: fixture.env)
    let plan = await service.plan(for: app)
    let leftover = try #require(plan.leftovers.first {
        $0.paths.contains { $0.standardizedFileURL.path == cacheFolder.standardizedFileURL.path }
    })
    // Both files share their blocks while both exist, so deleting the folder
    // frees less than the 2 MB apparent size.
    #expect(leftover.bytes < 2 * 1_048_576)
}

@MainActor
@Test func twoAppsWithSameNameLeaveTheFolderUnticked() async throws {
    let fixture = try Fixture()
    let first = try fixture.makeApp(at: "Applications/FixtureOne.app", bundleID: "com.one.fixture", name: "Fixture")
    _ = try fixture.makeApp(at: "Applications/FixtureTwo.app", bundleID: "com.two.fixture", name: "Fixture")
    let folder = try fixture.createDirectory("home/Library/Application Support/Fixture")

    let service = LiveAppsService(environment: fixture.env)
    let plan = await service.plan(for: first)
    let leftover = try #require(plan.leftovers.first {
        $0.paths.contains { $0.standardizedFileURL.path == folder.standardizedFileURL.path }
    })
    #expect(!leftover.tickedByDefault)
    if case .sharedWith(let names) = leftover.ownership {
        #expect(names.contains("Fixture"))
    } else {
        Issue.record("ambiguous name must be sharedWith, got \(leftover.ownership)")
    }
}

@Test func bundleEvidenceCollectsNestedIDsGroupsTeamNamesJobsAndReceipts() throws {
    let fixture = try Fixture()
    let app = try fixture.makeApp(
        bundleID: "com.example.fixture",
        name: "Fixture",
        executable: "FixtureExec",
        crProductDirName: "Example/FixtureProduct"
    )
    _ = try fixture.makeApp(
        at: "Applications/Fixture.app/Contents/PlugIns/Ext.appex",
        bundleID: "com.example.fixture.extension",
        name: "Ext"
    )
    fixture.configureCodesign(
        teamByPath: [app.url.path: "TEAM123"],
        entitlementsByPath: [app.url.path: ["group.com.example.fixture"]],
        pkgutilFiles: ["com.example.fixture": ["Applications/Fixture.app/Contents/MacOS/FixtureExec"]]
    )
    try fixture.writeFile("private/var/db/receipts/com.example.fixture.bom")
    _ = try fixture.writePlist("home/Library/LaunchAgents/com.example.fixture.agent.plist", [
        "Label": "com.example.fixture.agent",
        "ProgramArguments": [app.url.appendingPathComponent("Contents/MacOS/FixtureExec").path],
    ])

    let evidence = BundleEvidenceCollector(env: fixture.env).collect(app: app)

    #expect(evidence.nestedBundleIDs.contains("com.example.fixture.extension"))
    #expect(evidence.appGroups.contains("group.com.example.fixture"))
    #expect(evidence.teamID == "TEAM123")
    #expect(evidence.executableName == "FixtureExec")
    #expect(evidence.crProductDirName == "Example/FixtureProduct")
    #expect(evidence.productNames.contains("Fixture"))
    #expect(evidence.launchJobs.contains { $0.label == "com.example.fixture.agent" })
    #expect(evidence.receipts.contains { $0.packageID == "com.example.fixture" })
}

@MainActor
@Test func applicationSupportVendorSearchDepthIsTwoLevels() async throws {
    let fixture = try Fixture()
    let app = try fixture.makeApp(
        bundleID: "com.example.fixture",
        name: "Fixture",
        crProductDirName: "Example/FixtureProduct"
    )
    let product = try fixture.createDirectory("home/Library/Application Support/Example/FixtureProduct")
    let otherProduct = try fixture.createDirectory("home/Library/Application Support/Example/OtherProduct")

    let service = LiveAppsService(environment: fixture.env)
    let plan = await service.plan(for: app)

    let matched = try #require(plan.leftovers.first {
        $0.paths.contains { $0.standardizedFileURL.path == product.standardizedFileURL.path }
    })
    #expect(matched.tickedByDefault)
    if case .proven(let proof) = matched.ownership {
        #expect(proof == t("Folder data yang disebut di dalam app ini."))
    } else {
        Issue.record("expected CrProductDirName proof, got \(matched.ownership)")
    }
    #expect(!plan.leftovers.contains { $0.paths.contains { $0.standardizedFileURL.path == otherProduct.standardizedFileURL.path } })
}

@MainActor
@Test func allThreeLayersAreFound() async throws {
    let fixture = try Fixture()
    let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
    fixture.configureCodesign(
        teamByPath: [app.url.path: "TEAM123"],
        entitlementsByPath: [app.url.path: ["group.com.example.fixture"]],
        pkgutilFiles: ["com.example.fixture": ["Applications/Fixture.app/Contents/Info.plist"]],
        extensionsOutput: "*\t*\tTEAM123\tcom.example.fixture.extension (1.0/1.0)\tFixture Extension\t[activated enabled]"
    )
    let script = try fixture.createContainer(
        "home/Library/Application Scripts/group.com.example.fixture",
        identifier: "group.com.example.fixture"
    )
    let group = try fixture.createContainer(
        "home/Library/Group Containers/group.com.example.fixture",
        identifier: "group.com.example.fixture"
    )
    let daemon = try fixture.writePlist("Library/LaunchDaemons/com.example.fixture.daemon.plist", [
        "Label": "com.example.fixture.daemon",
        "ProgramArguments": [app.url.appendingPathComponent("Contents/MacOS/Fixture").path],
    ])
    let helper = try fixture.writeFile("Library/PrivilegedHelperTools/com.example.fixture.helper")
    _ = try fixture.writeFile("private/var/db/receipts/com.example.fixture.bom")

    let service = LiveAppsService(environment: fixture.env)
    let plan = await service.plan(for: app)

    let rootLayer = plan.leftovers.filter { $0.layer == .root }
    let deepLayer = plan.leftovers.filter { $0.layer == .deep }
    let surfaceLayer = plan.leftovers.filter { $0.layer == .surface }
    #expect(!rootLayer.isEmpty)
    #expect(!deepLayer.isEmpty)
    #expect(!surfaceLayer.isEmpty)

    #expect(plan.leftovers.contains { $0.paths.contains { $0.standardizedFileURL.path == script.standardizedFileURL.path } })
    #expect(plan.leftovers.contains { $0.paths.contains { $0.standardizedFileURL.path == group.standardizedFileURL.path } })
    #expect(plan.leftovers.contains { $0.paths.contains { $0.standardizedFileURL.path == daemon.standardizedFileURL.path } })
    #expect(plan.leftovers.contains { $0.paths.contains { $0.standardizedFileURL.path == helper.standardizedFileURL.path } })
    #expect(plan.leftovers.contains { $0.kind == .receipt })
    #expect(plan.leftovers.contains { $0.kind == .systemExtension && $0.layer == .root })
}

@MainActor
@Test func proofTextsUsePlainWordsWithoutJargon() async throws {
    let fixture = try Fixture()
    let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
    fixture.configureCodesign(
        teamByPath: [app.url.path: "TEAM123"],
        entitlementsByPath: [app.url.path: ["group.com.example.fixture"]],
        pkgutilFiles: ["com.example.fixture": ["Applications/Fixture.app/Contents/Info.plist"]]
    )
    _ = try fixture.writeFile("home/Library/Preferences/com.example.fixture.plist")
    _ = try fixture.writePlist("home/Library/LaunchAgents/com.example.fixture.agent.plist", [
        "Label": "com.example.fixture.agent",
        "ProgramArguments": [app.url.appendingPathComponent("Contents/MacOS/Fixture").path],
    ])
    _ = try fixture.writeFile("private/var/db/receipts/com.example.fixture.bom")

    let service = LiveAppsService(environment: fixture.env)
    let plan = await service.plan(for: app)
    let banned = ["bundle", "receipt", "job", "launchd", "admin"]
    for leftover in plan.leftovers {
        guard case .proven(let proof) = leftover.ownership else { continue }
        let lower = proof.lowercased()
        for word in banned {
            #expect(!lower.contains(word), "proof contains \(word): \(proof)")
        }
    }
}

@MainActor
@Test func scanOfOneAppStaysUnderTwoSecondsOnFiveThousandCandidates() async throws {
    let fixture = try Fixture()
    let app = try fixture.makeApp(bundleID: "com.example.fixture", name: "Fixture")
    let caches = fixture.url("home/Library/Caches")
    let support = fixture.url("home/Library/Application Support/Vendor")
    try FileManager.default.createDirectory(at: support, withIntermediateDirectories: true)
    let fileManager = FileManager.default
    for index in 0..<5000 {
        let parent = index < 2500 ? caches : support
        let url = parent.appendingPathComponent("candidate-\(index)")
        try fileManager.createDirectory(at: url, withIntermediateDirectories: true)
    }

    let service = LiveAppsService(environment: fixture.env)
    let start = ContinuousClock.now
    _ = await service.plan(for: app)
    let elapsed = start.duration(to: .now)
    #expect(elapsed < .seconds(2), "scan took \(elapsed)")
}
